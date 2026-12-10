import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';

void main() {
  group('nowPlayingUpNextIndexes (N2c)', () {
    // (length, current, repeatAll, count) -> indexes
    final cases = <(int, int?, bool, int, List<int>)>[
      (5, 1, false, 2, [2, 3]),
      (5, 3, false, 2, [4]),
      (5, 4, false, 2, []),
      (5, 4, true, 2, [0, 1]),
      (2, 0, true, 2, [1]),
      (1, 0, true, 2, []),
      (0, null, false, 2, []),
      (5, null, false, 2, []),
      (3, 2, true, 6, [0, 1]),
      // Never the current row, never a duplicate, however large count is.
      (4, 2, true, 9, [3, 0, 1]),
      (4, 0, false, 9, [1, 2, 3]),
      // A stale current index is no current row.
      (3, 5, true, 2, []),
      (3, -1, true, 2, []),
      (5, 1, false, 0, []),
    ];
    for (final (length, current, repeatAll, count, expected) in cases) {
      test('length $length, current $current, repeatAll $repeatAll, '
          'count $count -> $expected', () {
        expect(
          nowPlayingUpNextIndexes(
            length: length,
            current: current,
            repeatAll: repeatAll,
            count: count,
          ),
          expected,
        );
      });
    }
  });
  // NP-o2 (Q5): the stack form's peek never gets less than `minPeek` and takes
  // what the cover (up to its cap) and the controls leave.
  group('NowPlayingUpNextStackDelegate minPeek', () {
    const controlsH = 200.0;
    const gap = 20.0;
    const cap = 300.0;
    const minPeek = 232.0;

    Future<({double peekMax, Rect cover, Rect peek})> lay(
      WidgetTester tester,
      double height,
    ) async {
      var peekMax = -1.0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(400, height);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: height,
              child: CustomMultiChildLayout(
                delegate: NowPlayingUpNextStackDelegate(
                  cover: cap,
                  gap: gap,
                  minPeek: minPeek,
                ),
                children: <Widget>[
                  LayoutId(
                    id: NowPlayingUpNextStackDelegate.coverId,
                    child: const SizedBox(key: ValueKey('cover')),
                  ),
                  LayoutId(
                    id: NowPlayingUpNextStackDelegate.controlsId,
                    child: const SizedBox(width: 300, height: controlsH),
                  ),
                  LayoutId(
                    id: NowPlayingUpNextStackDelegate.peekId,
                    child: LayoutBuilder(
                      builder: (context, c) {
                        peekMax = c.maxHeight;
                        return SizedBox(
                          key: const ValueKey('peek'),
                          width: 300,
                          height: math.min(c.maxHeight, 400),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return (
        peekMax: peekMax,
        cover: tester.getRect(find.byKey(const ValueKey('cover'))),
        peek: tester.getRect(find.byKey(const ValueKey('peek'))),
      );
    }

    testWidgets('room to spare: the cover keeps its cap, the peek gets the '
        'rest', (tester) async {
      final r = await lay(tester, 1000);
      expect(r.cover.height, cap);
      expect(r.peekMax, 1000 - gap - controlsH - cap);
    });

    testWidgets('tight: the peek keeps minPeek and the cover shrinks', (
      tester,
    ) async {
      final r = await lay(tester, 700);
      expect(r.peekMax, minPeek);
      expect(r.cover.height, 700 - gap - controlsH - minPeek);
      expect(
        r.cover.height,
        greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
      );
    });

    testWidgets('too short even for minPeek: minPeek wins, the cover is 0, '
        'nothing negative', (tester) async {
      final r = await lay(tester, 400);
      expect(r.peekMax, minPeek);
      expect(r.cover.height, 0);
    });
  });
}
