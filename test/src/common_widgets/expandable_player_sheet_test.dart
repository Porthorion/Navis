import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/routing/desktop_layout.dart' show kMiniPlayerHeight;

import '../../helpers/haptics_spy.dart';
import '../../helpers/test_theme.dart';

import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

class _SheetHarness extends StatefulWidget {
  const new({
    required this.expandCalls,
    required this.collapseCalls,
    required this.progress,
    this.bottomInset = 0,
    this.onDragStart,
    this.onSwipeUp,
    this.removeBottomPadding = false,
    this.pageTaps,
    this.collapsedInsets = EdgeInsets.zero,
    this.collapsedRadius = 0,
    this.collapsedBelow = 0,
    this.collapsedCard,
  });

  final double collapsedBelow;
  final Widget? collapsedCard;
  final EdgeInsets collapsedInsets;
  final double collapsedRadius;
  final VoidCallback? onDragStart;
  final VoidCallback? onSwipeUp;

  /// When set, an opaque page sits behind the sheet and counts its taps.
  final ValueNotifier<int>? pageTaps;

  /// Like the shell's `_BottomNavInsetScope`, which removes the bottom padding
  /// the sheet would otherwise inherit from the system.
  final bool removeBottomPadding;
  final double bottomInset;
  final ValueNotifier<int> expandCalls;
  final ValueNotifier<int> collapseCalls;
  final ValueNotifier<double> progress;

  @override
  State<_SheetHarness> createState() => _SheetHarnessState();
}

class _SheetHarnessState extends State<_SheetHarness> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: testTheme(),
      home: Scaffold(
        body: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                TextButton(
                  onPressed: () => setState(() => _expanded = true),
                  child: const Text('expand'),
                ),
                TextButton(
                  onPressed: () => setState(() => _expanded = false),
                  child: const Text('collapse'),
                ),
              ],
            ),
            Expanded(
              child: SizedBox.expand(
                key: const Key('sheet-area'),
                child: Builder(
                  builder: (context) => _withPage(
                    _scoped(
                      context,
                      ExpandablePlayerSheet(
                        isExpanded: _expanded,
                        bottomInset: widget.bottomInset,
                        collapsedInsets: widget.collapsedInsets,
                        collapsedRadius: widget.collapsedRadius,
                        collapsedBelow: widget.collapsedBelow,
                        collapsedCard: widget.collapsedCard,
                        onDragStart: widget.onDragStart,
                        onSwipeUp: widget.onSwipeUp,
                        // Like the shell, mirror the reported state back in.
                        onExpand: () {
                          widget.expandCalls.value += 1;
                          setState(() => _expanded = true);
                        },
                        onCollapse: () {
                          widget.collapseCalls.value += 1;
                          setState(() => _expanded = false);
                        },
                        onProgressChanged: (value) {
                          widget.progress.value = value;
                        },
                        miniPlayer: const SizedBox(
                          key: Key('mini-player'),
                          height: kMiniPlayerHeight,
                          child: Text('Mini Player'),
                        ),
                        fullPlayer: const SizedBox(
                          key: Key('full-player'),
                          child: Text('Full Player'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _withPage(Widget sheet) {
    final taps = widget.pageTaps;
    if (taps == null) return sheet;
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            key: const Key('page'),
            behavior: HitTestBehavior.opaque,
            onTap: () => taps.value += 1,
          ),
        ),
        sheet,
      ],
    );
  }

  Widget _scoped(BuildContext context, Widget child) =>
      widget.removeBottomPadding
      ? MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: child,
        )
      : child;
}

void main() {
  testWidgets('animates expand and collapse lifecycle', (tester) async {
    final expandCalls = ValueNotifier<int>(0);
    final collapseCalls = ValueNotifier<int>(0);
    final progress = ValueNotifier<double>(0);

    await tester.pumpWidget(
      _SheetHarness(
        expandCalls: expandCalls,
        collapseCalls: collapseCalls,
        progress: progress,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mini-player')), findsOneWidget);

    await tester.tap(find.text('expand'));
    await tester.pumpAndSettle();

    expect(progress.value, closeTo(1, 0.01));
    // Mini player stays in the tree but is hidden via Opacity(0) when expanded.
    expect(find.byKey(const Key('mini-player')), findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(const Key('mini-player')),
              matching: find.byType(Opacity),
            ),
          )
          .opacity,
      closeTo(0, 0.01),
    );

    await tester.tap(find.text('collapse'));
    await tester.pumpAndSettle();

    expect(progress.value, closeTo(0, 0.01));
    expect(find.byKey(const Key('mini-player')), findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(const Key('mini-player')),
              matching: find.byType(Opacity),
            ),
          )
          .opacity,
      closeTo(1, 0.01),
    );
  });

  testWidgets('fling up expands and fling down collapses', (tester) async {
    final expandCalls = ValueNotifier<int>(0);
    final collapseCalls = ValueNotifier<int>(0);
    final progress = ValueNotifier<double>(0);

    await tester.pumpWidget(
      _SheetHarness(
        expandCalls: expandCalls,
        collapseCalls: collapseCalls,
        progress: progress,
      ),
    );
    await tester.pumpAndSettle();

    await tester.fling(
      find.byKey(const Key('mini-player')),
      const Offset(0, -600),
      1200,
    );
    await tester.pumpAndSettle();

    expect(progress.value, closeTo(1, 0.01));

    await tester.fling(
      find.byKey(const Key('full-player')),
      const Offset(0, 600),
      1200,
    );
    await tester.pumpAndSettle();

    expect(progress.value, closeTo(0, 0.01));
  });

  testWidgets('switches player surfaces immediately for reduced motion', (
    tester,
  ) async {
    final expandCalls = ValueNotifier<int>(0);
    final collapseCalls = ValueNotifier<int>(0);
    final progress = ValueNotifier<double>(0);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _SheetHarness(
          expandCalls: expandCalls,
          collapseCalls: collapseCalls,
          progress: progress,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('expand'));
    await tester.pump();
    expect(progress.value, 1);

    await tester.tap(find.text('collapse'));
    await tester.pump();
    expect(progress.value, 0);
  });

  group('drag tracking', () {
    Future<_Rig> pumpRig(WidgetTester tester, {double bottomInset = 0}) async {
      final rig = _Rig();
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
          bottomInset: bottomInset,
        ),
      );
      await tester.pumpAndSettle();
      return rig;
    }

    double panelTop(WidgetTester tester) => tester
        .getTopLeft(find.byKey(const Key('full-player'), skipOffstage: false))
        .dy;

    testWidgets('full player is hidden while collapsed', (tester) async {
      await pumpRig(tester);

      expect(find.byKey(const Key('full-player')), findsNothing);
      expect(
        find.byKey(const Key('full-player'), skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('panel top starts at the mini player top and tracks the '
        'finger 1:1, including the touch slop', (tester) async {
      await pumpRig(tester, bottomInset: 80);
      final miniTop = tester.getTopLeft(find.byKey(const Key('mini-player')));
      final sheetBottom = tester
          .getBottomLeft(find.byKey(const Key('sheet-area')))
          .dy;
      expect(miniTop.dy, closeTo(sheetBottom - 80 - 64, 0.5));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(const Offset(0, -100));
      await tester.pump();
      expect(panelTop(tester), closeTo(miniTop.dy - 100, 0.5));

      await gesture.moveBy(const Offset(0, -50));
      await tester.pump();
      expect(panelTop(tester), closeTo(miniTop.dy - 150, 0.5));

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('panel top follows a downward drag from the expanded sheet', (
      tester,
    ) async {
      await pumpRig(tester);
      await tester.tap(find.text('expand'));
      await tester.pumpAndSettle();
      expect(
        panelTop(tester),
        closeTo(tester.getTopLeft(find.byKey(const Key('sheet-area'))).dy, 0.5),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('full-player'))),
      );
      final top = panelTop(tester);
      await gesture.moveBy(const Offset(0, 120));
      await tester.pump();
      expect(panelTop(tester), closeTo(top + 120, 0.5));

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('onExpand and onCollapse fire at drag release, before the '
        'settle animation finishes', (tester) async {
      final rig = await pumpRig(tester);

      final up = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await up.moveBy(const Offset(0, -150));
      await up.moveBy(const Offset(0, -150));
      await tester.pump(const Duration(milliseconds: 16));
      expect(rig.expandCalls.value, 0, reason: 'not while dragging');
      await up.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(rig.progress.value, inExclusiveRange(0, 1));
      expect(rig.expandCalls.value, 1, reason: 'reported at release');

      await tester.pumpAndSettle();
      expect(rig.progress.value, closeTo(1, 0.01));
      expect(rig.expandCalls.value, 1);

      final down = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('full-player'))),
      );
      await down.moveBy(const Offset(0, 150));
      await down.moveBy(const Offset(0, 150));
      await tester.pump(const Duration(milliseconds: 16));
      expect(rig.collapseCalls.value, 0, reason: 'not while dragging');
      await down.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(rig.progress.value, inExclusiveRange(0, 1));
      expect(rig.collapseCalls.value, 1, reason: 'reported at release');

      await tester.pumpAndSettle();
      expect(rig.progress.value, closeTo(0, 0.01));
      expect(rig.collapseCalls.value, 1);
      expect(rig.expandCalls.value, 1);
    });

    testWidgets('onDragStart fires once per drag, before any callback', (
      tester,
    ) async {
      final rig = _Rig();
      var dragStarts = 0;
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
          onDragStart: () => dragStarts++,
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(const Offset(0, -100));
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      expect(dragStarts, 1);
      expect(rig.expandCalls.value, 0);

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a short drag snaps back without calling onExpand', (
      tester,
    ) async {
      final rig = await pumpRig(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(rig.progress.value, 0);
      expect(rig.expandCalls.value, 0);
    });

    testWidgets('releasing a drag mid-way is a Player Gesture haptic', (
      tester,
    ) async {
      final rig = await pumpRig(tester);
      final spy = HapticsSpy.install(tester);

      Future<void> dragMidway() async {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('mini-player'))),
        );
        await gesture.moveBy(const Offset(0, -40));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      NavisHaptics.prefs = HapticsPrefs.fromColumns(
        true,
        HapticCategory.playerGestures.bit,
      );
      await dragMidway();
      expect(await spy.take(tester), isEmpty, reason: 'category off');

      NavisHaptics.prefs = HapticsPrefs.fromColumns(
        true,
        HapticCategory.playbackButtons.bit,
      );
      await dragMidway();
      expect(await spy.take(tester), ['dragEnd'], reason: 'category on');
      expect(rig.progress.value, 0);
    });

    testWidgets('reduced motion jumps to the target on release and reports '
        'it', (tester) async {
      final rig = _Rig();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: _SheetHarness(
            expandCalls: rig.expandCalls,
            collapseCalls: rig.collapseCalls,
            progress: rig.progress,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final up = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await up.moveBy(const Offset(0, -300));
      await up.up();
      await tester.pump();
      expect(rig.progress.value, 1);
      expect(rig.expandCalls.value, 1);
      expect(find.byKey(const Key('full-player')), findsOneWidget);

      final down = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('full-player'))),
      );
      await down.moveBy(const Offset(0, 300));
      await down.up();
      await tester.pump();
      expect(rig.progress.value, 0);
      expect(rig.collapseCalls.value, 1);
    });
  });

  group('mini player at the panel edge', () {
    Future<_Rig> pumpRig(
      WidgetTester tester, {
      ValueNotifier<int>? taps,
    }) async {
      final rig = _Rig();
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
          bottomInset: 80,
          pageTaps: taps,
        ),
      );
      await tester.pumpAndSettle();
      return rig;
    }

    double miniOpacity(WidgetTester tester) => tester
        .widget<Opacity>(
          find.ancestor(
            of: find.byKey(const Key('mini-player')),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;

    /// Drags the open mini player to [progress] and holds the finger there.
    Future<TestGesture> dragTo(
      WidgetTester tester,
      _Rig rig,
      double progress,
    ) async {
      final miniTop = tester
          .getTopLeft(find.byKey(const Key('mini-player')))
          .dy;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(Offset(0, -progress * miniTop));
      await tester.pump();
      expect(rig.progress.value, closeTo(progress, 0.01));
      return gesture;
    }

    testWidgets('at 5% it rides on top of the panel edge, still visible; '
        'by 15% it is gone and stops taking hits', (tester) async {
      final rig = await pumpRig(tester);
      final miniTop = tester.getTopLeft(find.byKey(const Key('mini-player')));
      final gesture = await dragTo(tester, rig, 0.05);

      final panelTop = tester
          .getTopLeft(find.byKey(const Key('full-player')))
          .dy;
      expect(
        tester.getTopLeft(find.byKey(const Key('mini-player'))).dy,
        closeTo(panelTop, 0.5),
        reason: 'moves with the panel edge',
      );
      expect(panelTop, lessThan(miniTop.dy));
      expect(miniOpacity(tester), inInclusiveRange(0.5, 0.95));
      final at = tester.getCenter(find.byKey(const Key('mini-player')));
      final targets = tester
          .hitTestOnBinding(at)
          .path
          .map((entry) => entry.target)
          .toList();
      expect(
        targets,
        contains(tester.renderObject(find.byKey(const Key('mini-player')))),
        reason: 'mini player takes the touch',
      );
      expect(
        tester.getRect(find.byKey(const Key('full-player'))).contains(at),
        isTrue,
        reason: 'the panel is under it, so it is painted above the panel',
      );
      expect(
        targets,
        isNot(
          contains(tester.renderObject(find.byKey(const Key('full-player')))),
        ),
      );

      await gesture.moveBy(Offset(0, -0.12 * miniTop.dy));
      await tester.pump();
      expect(rig.progress.value, greaterThanOrEqualTo(0.15));
      expect(miniOpacity(tester), 0);
      expect(
        find.descendant(
          of: find.byType(IgnorePointer),
          matching: find.byKey(const Key('mini-player')),
        ),
        findsWidgets,
      );
      final late = tester
          .hitTestOnBinding(at)
          .path
          .map((entry) => entry.target);
      expect(
        late,
        isNot(
          contains(tester.renderObject(find.byKey(const Key('mini-player')))),
        ),
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a collapse lands the panel with the mini player fading in on '
        'its edge, fully opaque at progress 0', (tester) async {
      final rig = await pumpRig(tester);
      await tester.tap(find.text('expand'));
      await tester.pumpAndSettle();
      expect(miniOpacity(tester), 0);

      await tester.tap(find.text('collapse'));
      final opacities = <double>[];
      for (var i = 0; i < 40 && rig.progress.value > 0; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        opacities.add(miniOpacity(tester));
        if (rig.progress.value > 0 && rig.progress.value < 0.15) {
          expect(
            tester.getTopLeft(find.byKey(const Key('mini-player'))).dy,
            closeTo(
              tester
                  .getTopLeft(
                    find.byKey(const Key('full-player'), skipOffstage: false),
                  )
                  .dy,
              0.5,
            ),
          );
        }
      }
      await tester.pumpAndSettle();
      expect(rig.progress.value, 0);
      expect(miniOpacity(tester), 1);
      expect(
        opacities.where((o) => o > 0 && o < 1),
        isNotEmpty,
        reason: 'fades in over the tail, no single-frame pop: $opacities',
      );
    });

    testWidgets('mid-settle, a tap above the panel top edge reaches the page', (
      tester,
    ) async {
      final taps = ValueNotifier<int>(0);
      final rig = await pumpRig(tester, taps: taps);
      final miniTop = tester.getTopLeft(find.byKey(const Key('mini-player')));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(Offset(0, -0.4 * miniTop.dy));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(rig.progress.value, inExclusiveRange(0, 1));
      final edge = tester
          .getTopLeft(find.byKey(const Key('full-player'), skipOffstage: false))
          .dy;
      expect(edge, greaterThan(40));

      await tester.tapAt(Offset(200, edge - 20));
      expect(taps.value, 1, reason: 'above the edge is the page');
      await tester.tapAt(Offset(200, edge + 20));
      expect(taps.value, 1, reason: 'below the edge is the panel');
      await tester.pumpAndSettle();
    });
  });

  group('layering and release', () {
    testWidgets('mid-drag the panel covers the mini player and takes its hits', (
      tester,
    ) async {
      final rig = _Rig();
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
          bottomInset: 80,
        ),
      );
      await tester.pumpAndSettle();
      final miniCenter = tester.getCenter(find.byKey(const Key('mini-player')));

      final gesture = await tester.startGesture(miniCenter);
      await gesture.moveBy(const Offset(0, -150));
      await tester.pump();
      await gesture.up();
      // Released mid-travel: the settle is running and the panel is on its way.
      await tester.pump(const Duration(milliseconds: 16));
      expect(rig.progress.value, inExclusiveRange(0, 0.5));

      final hit = tester.hitTestOnBinding(miniCenter);
      final targets = hit.path.map((entry) => entry.target).toList();
      expect(
        targets,
        contains(tester.renderObject(find.byKey(const Key('full-player')))),
        reason: 'the panel is on top of the mini player',
      );
      expect(
        targets,
        isNot(
          contains(tester.renderObject(find.byKey(const Key('mini-player')))),
        ),
      );
      await tester.pumpAndSettle();
    });

    testWidgets('a fast fling is not restarted when the parent mirrors the '
        'reported state back in', (tester) async {
      final rig = _Rig();
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
        ),
      );
      await tester.pumpAndSettle();

      await tester.fling(
        find.byKey(const Key('mini-player')),
        const Offset(0, -200),
        8000,
      );
      final samples = <double>[];
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        samples.add(rig.progress.value);
      }
      // The release flings at the 6x cap. Re-flinging at 2.5x when the parent
      // flips `isExpanded` slows it: the third frame is at ~0.55 instead of
      // ~0.60.
      expect(samples[2], greaterThan(0.58), reason: 'samples: $samples');
      await tester.pumpAndSettle();
    });

    group('queue swipe guard', () {
      Future<int> swipeUpFrom(WidgetTester tester, double bottomGap) async {
        tester.view
          ..devicePixelRatio = 1
          ..padding = const FakeViewPadding(bottom: 100)
          ..viewPadding = const FakeViewPadding(bottom: 100);
        addTearDown(() {
          tester.view
            ..resetDevicePixelRatio()
            ..resetPadding()
            ..resetViewPadding();
        });
        var swipeUps = 0;
        final rig = _Rig();
        await tester.pumpWidget(
          _SheetHarness(
            expandCalls: rig.expandCalls,
            collapseCalls: rig.collapseCalls,
            progress: rig.progress,
            onSwipeUp: () => swipeUps++,
            removeBottomPadding: true,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('expand'));
        await tester.pumpAndSettle();

        final height = tester.view.physicalSize.height;
        await tester.flingFrom(
          Offset(100, height - bottomGap),
          const Offset(0, -150),
          2000,
        );
        await tester.pumpAndSettle();
        return swipeUps;
      }

      testWidgets('is lengthened by the system inset the shell scope removes', (
        tester,
      ) async {
        // 150 px above the screen bottom: outside the 120 px base guard, but
        // inside it once the 100 px system inset is added.
        expect(await swipeUpFrom(tester, 150), 0);
      });

      testWidgets('lets a swipe from higher up open the queue', (tester) async {
        expect(await swipeUpFrom(tester, 300), 1);
      });

      testWidgets('a swipe-up release just under the edge is one haptic, not '
          'a settle plus the queue open', (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        var swipeUps = 0;
        final rig = _Rig();
        await tester.pumpWidget(
          _SheetHarness(
            expandCalls: rig.expandCalls,
            collapseCalls: rig.collapseCalls,
            progress: rig.progress,
            onSwipeUp: () => swipeUps++,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('expand'));
        await tester.pumpAndSettle();
        final spy = HapticsSpy.install(tester);

        final height = tester.view.physicalSize.height;
        // Pointer timestamps are explicit: the velocity needs real times.
        Duration ms(int v) => Duration(milliseconds: v);
        final gesture = await tester.startGesture(Offset(100, height - 300));
        await gesture.moveBy(const Offset(0, 30), timeStamp: ms(20));
        await gesture.moveBy(const Offset(0, 14), timeStamp: ms(60));
        await tester.pump();
        expect(rig.progress.value, inExclusiveRange(0.97, 1));
        await gesture.moveBy(const Offset(0, -1), timeStamp: ms(64));
        await gesture.moveBy(const Offset(0, -2), timeStamp: ms(68));
        await gesture.moveBy(const Offset(0, -2), timeStamp: ms(72));
        await tester.pump();
        expect(rig.progress.value, inExclusiveRange(0.97, 1));
        await gesture.up(timeStamp: ms(74));
        await tester.pumpAndSettle();
        expect(swipeUps, 1);
        expect(await spy.take(tester), isEmpty);
      });
    });
  });
  group('panel clip continuity', () {
    // The panel's own clip: the ClipRRect directly above the full player.
    ClipRRect panelClip(WidgetTester tester) => tester.widget<ClipRRect>(
      find
          .ancestor(
            of: find.byKey(const Key('full-player'), skipOffstage: false),
            matching: find.byType(ClipRRect, skipOffstage: false),
          )
          .first,
    );

    Future<void> dragTo(WidgetTester tester, _Rig rig, double progress) async {
      final miniTop = tester
          .getTopLeft(find.byKey(const Key('mini-player')))
          .dy;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(Offset(0, -progress * miniTop));
      await tester.pump();
      expect(rig.progress.value, closeTo(progress, 0.05)); // touch slop
      addTearDown(gesture.up);
    }

    Future<_Rig> pumpRig(
      WidgetTester tester, {
      EdgeInsets insets = EdgeInsets.zero,
      double radius = 0,
    }) async {
      final rig = _Rig();
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
          bottomInset: 80,
          collapsedInsets: insets,
          collapsedRadius: radius,
        ),
      );
      await tester.pumpAndSettle();
      return rig;
    }

    testWidgets('zero insets and radius never clip the panel', (tester) async {
      final rig = await pumpRig(tester);
      expect(panelClip(tester).clipBehavior, Clip.none);
      await dragTo(tester, rig, 0.05);
      expect(panelClip(tester).clipBehavior, Clip.none);
      await tester.pumpAndSettle();
      await tester.tap(find.text('expand'));
      await tester.pumpAndSettle();
      expect(panelClip(tester).clipBehavior, Clip.none);
    });

    testWidgets('insets clip the panel only over the first 15% of travel', (
      tester,
    ) async {
      final rig = await pumpRig(
        tester,
        insets: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        radius: 16,
      );
      expect(panelClip(tester).clipBehavior, Clip.antiAlias);
      await dragTo(tester, rig, 0.05);
      final early = panelClip(tester);
      expect(early.clipBehavior, Clip.antiAlias);
      expect(early.clipper, isNotNull);
      await tester.pumpAndSettle();
      await tester.tap(find.text('expand'));
      await tester.pumpAndSettle();
      expect(panelClip(tester).clipBehavior, Clip.none);
    });

    testWidgets('the panel stays mounted across the clip change', (
      tester,
    ) async {
      final rig = await pumpRig(
        tester,
        insets: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        radius: 16,
      );
      final before = tester.element(
        find.byKey(const Key('full-player'), skipOffstage: false),
      );
      await dragTo(tester, rig, 0.2);
      expect(
        tester.element(find.byKey(const Key('full-player'))),
        same(before),
      );
      expect(panelClip(tester).clipBehavior, Clip.none);
    });
  });

  group('panel closes into the collapsed object', () {
    const insets = EdgeInsets.fromLTRB(12, 4, 12, 8);
    Finder fullPlayer() =>
        find.byKey(const Key('full-player'), skipOffstage: false);

    // The panel window in screen coordinates.
    Rect window(WidgetTester tester) {
      final clip = find
          .ancestor(
            of: fullPlayer(),
            matching: find.byType(ClipRRect, skipOffstage: false),
          )
          .first;
      final box = tester.renderObject<RenderBox>(clip);
      return tester
          .widget<ClipRRect>(clip)
          .clipper!
          .getClip(box.size)
          .outerRect
          .shift(box.localToGlobal(Offset.zero));
    }

    Future<_Rig> pumpRig(
      WidgetTester tester, {
      EdgeInsets insets = insets,
      double below = 0,
      Widget? card,
      ValueNotifier<int>? pageTaps,
    }) async {
      final rig = _Rig();
      await tester.pumpWidget(
        _SheetHarness(
          expandCalls: rig.expandCalls,
          collapseCalls: rig.collapseCalls,
          progress: rig.progress,
          bottomInset: 80,
          collapsedInsets: insets,
          collapsedRadius: insets == EdgeInsets.zero ? 0 : 16,
          collapsedBelow: below,
          collapsedCard: card,
          pageTaps: pageTaps,
        ),
      );
      await tester.pumpAndSettle();
      return rig;
    }

    // Drags the mini player up past the touch slop, then back to [dy] up.
    Future<void> dragUp(WidgetTester tester, double dy) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      await gesture.moveBy(const Offset(0, -60));
      await gesture.moveBy(Offset(0, 60 - dy));
      await tester.pump();
      addTearDown(gesture.up);
    }

    for (final (label, below) in <(String, double)>[
      ('unmerged', 0),
      ('merged', 48),
    ]) {
      testWidgets('$label: the window ends on the object as it lands', (
        tester,
      ) async {
        final rig = await pumpRig(tester, below: below);
        final mini = tester.getRect(find.byKey(const Key('mini-player')));
        final sheetBottom = tester
            .getRect(find.byType(ExpandablePlayerSheet))
            .bottom;
        final bottom = below > 0
            ? sheetBottom - (80 - below)
            : mini.bottom - insets.bottom;

        await dragUp(tester, 1);
        expect(rig.progress.value, inExclusiveRange(0, 0.004));
        final rect = window(tester);
        expect(rect.bottom, closeTo(bottom, 2));
        expect(rect.left, closeTo(insets.left, 1));
      });
    }

    testWidgets('the card fills the window and takes no hits or semantics', (
      tester,
    ) async {
      var taps = 0;
      final handle = tester.ensureSemantics();
      await pumpRig(
        tester,
        card: GestureDetector(
          key: const Key('card'),
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: Semantics(label: 'card', child: const SizedBox.expand()),
        ),
      );
      expect(find.byKey(const Key('card')), findsNothing, reason: 'at rest');
      await dragUp(tester, 20);
      expect(
        tester.getRect(find.byKey(const Key('card'))),
        rectMoreOrLessEquals(window(tester), epsilon: 0.01),
      );
      await tester.tapAt(tester.getRect(find.byKey(const Key('card'))).center);
      expect(taps, 0);
      expect(find.bySemanticsLabel('card'), findsNothing);
      handle.dispose();
    });

    testWidgets('the card fades with the mini player over the tail', (
      tester,
    ) async {
      final rig = await pumpRig(tester, card: const SizedBox(key: Key('card')));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini-player'))),
      );
      addTearDown(gesture.up);
      double opacity() => tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(const Key('card')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      await gesture.moveBy(const Offset(0, -60));
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      expect(rig.progress.value, inExclusiveRange(0.01, 0.14));
      expect(
        opacity(),
        closeTo(1 - rig.progress.value / ExpandablePlayerSheet.edgeFade, 1e-6),
      );
      await gesture.moveBy(const Offset(0, -300));
      await tester.pump();
      expect(rig.progress.value, greaterThan(ExpandablePlayerSheet.edgeFade));
      expect(opacity(), 0);
    });

    testWidgets('the panel keeps taking taps below its closing window', (
      tester,
    ) async {
      final pageTaps = ValueNotifier<int>(0);
      addTearDown(pageTaps.dispose);
      await pumpRig(tester, pageTaps: pageTaps);
      await dragUp(tester, 5);
      final sheet = tester.getRect(find.byType(ExpandablePlayerSheet));
      final below = Offset(sheet.center.dx, sheet.bottom - 10);
      expect(window(tester).contains(below), isFalse);
      await tester.tapAt(below);
      expect(pageTaps.value, 0, reason: 'the bar strip is still covered');
    });

    testWidgets('zero insets and radius never clip the panel or its hits', (
      tester,
    ) async {
      final pageTaps = ValueNotifier<int>(0);
      addTearDown(pageTaps.dispose);
      await pumpRig(tester, insets: EdgeInsets.zero, pageTaps: pageTaps);
      ClipRRect clip() => tester.widget<ClipRRect>(
        find
            .ancestor(
              of: fullPlayer(),
              matching: find.byType(ClipRRect, skipOffstage: false),
            )
            .first,
      );
      expect(clip().clipBehavior, Clip.none);
      await dragUp(tester, 20);
      expect(clip().clipBehavior, Clip.none);
      final sheet = tester.getRect(find.byType(ExpandablePlayerSheet));
      await tester.tapAt(Offset(sheet.center.dx, sheet.bottom - 10));
      expect(pageTaps.value, 0, reason: 'the panel still covers the bar strip');
    });
  });

  testWidgets('mounting already expanded reports progress outside of build', (
    tester,
  ) async {
    // The shell mounts a new sheet expanded when it folds from the rail layout
    // while Now Playing is open; its progress notifier drives a rebuilding
    // ValueListenableBuilder, which threw "markNeedsBuild during build".
    final progress = ValueNotifier<double>(0);
    final mounted = ValueNotifier<bool>(false);
    addTearDown(progress.dispose);
    addTearDown(mounted.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(),
        home: Scaffold(
          // Siblings, like the shell's body and its bottom navigation: the
          // listener is not inside the subtree that mounts the sheet.
          body: Stack(
            children: <Widget>[
              ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (context, value, _) => Text('p=$value'),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: mounted,
                builder: (context, showSheet, _) => showSheet
                    ? ExpandablePlayerSheet(
                        isExpanded: true,
                        onExpand: () {},
                        onCollapse: () {},
                        onProgressChanged: (value) => progress.value = value,
                        miniPlayer: const SizedBox(height: kMiniPlayerHeight),
                        fullPlayer: const SizedBox(),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
    mounted.value = true;
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(progress.value, 1.0);
  });
  // N3 E2: the tapped path runs 300 ms open / 240 ms close on
  // Easing.standard, with explicit pumps only. The spring (`fling`) fails the
  // value checks; green once `didUpdateWidget` uses animateTo / animateBack.
  Future<(ValueNotifier<int>, ValueNotifier<int>, ValueNotifier<double>)>
  pumpN3(WidgetTester tester) async {
    final expandCalls = ValueNotifier<int>(0);
    final collapseCalls = ValueNotifier<int>(0);
    final progress = ValueNotifier<double>(0);
    await tester.pumpWidget(
      _SheetHarness(
        expandCalls: expandCalls,
        collapseCalls: collapseCalls,
        progress: progress,
      ),
    );
    await tester.pumpAndSettle();
    return (expandCalls, collapseCalls, progress);
  }

  // Build frame, then the ticker's start frame (elapsed 0).
  Future<void> start(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  Future<void> openFully(WidgetTester tester) async {
    await tester.tap(find.text('expand'));
    await tester.pumpAndSettle();
  }

  Duration ms(int n) => Duration(milliseconds: n);

  testWidgets('N3 (a) tap open runs 300 ms on the standard curve', (
    tester,
  ) async {
    final (_, _, progress) = await pumpN3(tester);
    await tester.tap(find.text('expand'));
    await start(tester);
    expect(progress.value, closeTo(0, 1e-3));
    await tester.pump(ms(150));
    expect(progress.value, closeTo(Easing.standard.transform(0.5), 1e-3));
    await tester.pump(ms(150));
    expect(progress.value, closeTo(1, 1e-3));
    await tester.pump(ms(1000));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('N3 (b) tap close runs 240 ms and never re-expands', (
    tester,
  ) async {
    final (expandCalls, collapseCalls, progress) = await pumpN3(tester);
    await openFully(tester);
    final expands = expandCalls.value;
    final collapses = collapseCalls.value;
    await tester.tap(find.text('collapse'));
    await start(tester);
    await tester.pump(ms(120));
    expect(progress.value, closeTo(1 - Easing.standard.transform(0.5), 1e-3));
    await tester.pump(ms(120));
    expect(progress.value, closeTo(0, 1e-3));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();
    // animateTo(0) would end `completed` and report expand through onExpand.
    expect(expandCalls.value, expands);
    expect(collapseCalls.value, lessThanOrEqualTo(collapses + 1));
    expect(progress.value, closeTo(0, 1e-3));
  });

  testWidgets('N3 (b2) tap open during a close restarts and reaches 1', (
    tester,
  ) async {
    final (_, _, progress) = await pumpN3(tester);
    await openFully(tester);
    await tester.tap(find.text('collapse'));
    await start(tester);
    await tester.pump(ms(120));
    // Mid-close at exactly the 240 ms curve; the spring is elsewhere.
    expect(progress.value, closeTo(1 - Easing.standard.transform(0.5), 1e-3));
    await tester.tap(find.text('expand'));
    await tester.pump();
    var last = progress.value;
    for (var i = 0; i < 30 && progress.value < 0.999; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(progress.value, greaterThanOrEqualTo(last - 1e-9));
      last = progress.value;
    }
    expect(progress.value, closeTo(1, 1e-3));
  });

  testWidgets('N3 (c) reversal at 150 ms of an open scales by distance', (
    tester,
  ) async {
    final (_, _, progress) = await pumpN3(tester);
    await tester.tap(find.text('expand'));
    await start(tester);
    await tester.pump(ms(150));
    final v0 = progress.value;
    expect(v0, closeTo(Easing.standard.transform(0.5), 1e-3));
    await tester.tap(find.text('collapse'));
    await start(tester);
    var elapsed = 0;
    while (progress.value > 1e-3 && elapsed < 600) {
      await tester.pump(const Duration(milliseconds: 16));
      elapsed += 16;
    }
    expect(elapsed, lessThanOrEqualTo((240 * v0).ceil() + 16));
  });

  testWidgets('N3 (d) a drag during the open animation takes over', (
    tester,
  ) async {
    // Pin: `_handleDragUpdate` assigns the controller, which stops the
    // animation. Green at baseline too.
    final (_, _, progress) = await pumpN3(tester);
    await tester.tap(find.text('expand'));
    await start(tester);
    await tester.pump(ms(100));
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('full-player'))),
    );
    final before = progress.value;
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final held = progress.value;
    expect(held, lessThan(before));
    await tester.pump(const Duration(milliseconds: 400));
    expect(progress.value, closeTo(held, 0.02));
    await g.up();
    await tester.pumpAndSettle();
  });
}

class _Rig {
  final expandCalls = ValueNotifier<int>(0);
  final collapseCalls = ValueNotifier<int>(0);
  final progress = ValueNotifier<double>(0);
}
