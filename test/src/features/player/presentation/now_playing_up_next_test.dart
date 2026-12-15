import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

  // NPW1 P1, QU1 E: the peek is paid from the slack (gaps to their minima) before the
  // cover shrinks, so a normal phone rests on a large cover.
  group('nowPlayingPeekReflow + nowPlayingPeekStopFit (QU1 E)', () {
    Future<void> fit(
      WidgetTester tester, {
      required double width,
      required double body,
      required void Function(
        ({int rows, NowPlayingPhoneLayout layout}) fit,
        double peekHeight,
      )
      check,
      double scale = 1,
      bool info = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Builder(
              builder: (context) {
                final full = NowPlayingPhoneLayout.compute(
                  width: width,
                  height: body,
                  textScaler: TextScaler.linear(scale),
                  showInfoChip: info,
                );
                final stop = nowPlayingPeekStopFit(
                  context,
                  bodyHeight: body,
                  fits: (reserve) =>
                      nowPlayingPeekReflow(full, reserve).artSize >=
                      NowPlayingPhoneLayout.artFloorMin,
                );
                final reserve =
                    nowPlayingUpNextPeekHeight(
                      context,
                      stop.rows,
                      compact: true,
                    ) +
                    nowPlayingUpNextRowGap;
                check((
                  rows: stop.rows,
                  layout: nowPlayingPeekReflow(full, reserve),
                ), reserve);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
    }

    // The column's blocks plus the peek add up to the body: no overflow and
    // nothing left over above the cover.
    double total(NowPlayingPhoneLayout l, double peek) =>
        l.aboveArt +
        l.artSize +
        l.artToTitle +
        l.titleBlock +
        l.afterTitle +
        l.infoBlock +
        l.afterInfo +
        l.seekBlock +
        l.afterSeek +
        l.transportBlock +
        l.afterTransport +
        l.actionBlock +
        l.bottom +
        peek;

    testWidgets('390x844 (body 774): cover above its floor, normal tier', (
      tester,
    ) async {
      await fit(
        tester,
        width: 390,
        body: 774,
        check: (r, peek) {
          expect(r.rows, inInclusiveRange(2, 3));
          expect(r.layout.tier, NowPlayingPhoneTier.normal);
          expect(r.layout.foldAlbum, isFalse);
          expect(
            r.layout.artSize,
            greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
          );
          expect(total(r.layout, 0), closeTo(774, 0.5));
        },
      );
    });

    testWidgets('412x915 (body 845): tall tier kept, two rows', (tester) async {
      await fit(
        tester,
        width: 412,
        body: 845,
        check: (r, peek) {
          expect(r.rows, inInclusiveRange(2, 3));
          expect(r.layout.tier, NowPlayingPhoneTier.tall);
          expect(r.layout.titleSize, 24);
          expect(r.layout.largeTransport, isTrue);
          expect(r.layout.artSize, greaterThanOrEqualTo(280));
          expect(total(r.layout, 0), closeTo(845, 0.5));
        },
      );
    });

    testWidgets('320x568: the cover keeps its floor, rows only while it fits', (
      tester,
    ) async {
      await fit(
        tester,
        width: 320,
        body: 500,
        check: (r, peek) {
          expect(r.rows, lessThanOrEqualTo(1));
          expect(
            r.layout.artSize,
            greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
          );
        },
      );
    });

    testWidgets(
      '390 at text 2.0: cover at least 120, rows only while it fits',
      (tester) async {
        await fit(
          tester,
          width: 390,
          body: 774,
          scale: 2,
          check: (r, peek) {
            expect(r.rows, inInclusiveRange(0, 3));
            expect(r.layout.artSize, greaterThanOrEqualTo(120));
            expect(total(r.layout, 0), closeTo(774, 0.5));
          },
        );
      },
    );
  });
}
