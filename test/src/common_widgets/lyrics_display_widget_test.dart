import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';

import '../../helpers/adaptive_test_harness.dart';

void main() {
  for (final realLyrics in [false, true]) {
    testWidgets(
      'instrumental empty state yields to real lyrics: real=$realLyrics',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LyricsDisplayWidget(
                lyrics: LyricsList(value: realLyrics ? 'real words' : null),
                instrumental: true,
                currentPosition: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Instrumental'),
          realLyrics ? findsNothing : findsOneWidget,
        );
        if (realLyrics) {
          expect(find.textContaining('real words'), findsOneWidget);
        }
        expect(find.text('No Lyrics Available'), findsNothing);
      },
    );
  }

  LyricsList longLyrics() => LyricsList(
    structuredLyrics: [
      StructuredLyrics(
        synced: true,
        line: List.generate(
          70,
          (i) => LyricLine(start: i * 1000, value: 'Line $i'),
        ),
      ),
    ],
  );

  Future<void> showLyrics(WidgetTester tester, List<Duration> seeks) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsDisplayWidget(
            lyrics: longLyrics(),
            currentPosition: const Duration(seconds: 10),
            onSeek: seeks.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('wheel browsing postpones following from the final interaction', (
    tester,
  ) async {
    final seeks = <Duration>[];
    await showLyrics(tester, seeks);
    final at = tester.getCenter(find.byType(LyricsDisplayWidget));
    Future<void> wheel() async {
      await tester.sendEventToBinding(
        PointerScrollEvent(position: at, scrollDelta: const Offset(0, 200)),
      );
      await tester.pump();
    }

    await wheel();
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await wheel();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    expect(seeks, isEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.my_location), findsNothing);
    expect(seeks, isEmpty);
  });

  testWidgets('touch browsing pauses following; tapping a line seeks once', (
    tester,
  ) async {
    final seeks = <Duration>[];
    await showLyrics(tester, seeks);
    expect(seeks, isEmpty);
    await tester.tap(find.text('Line 10'));
    await tester.pump();
    expect(seeks, [const Duration(seconds: 10)]);
    seeks.clear();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(LyricsDisplayWidget)),
    );
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(seeks, isEmpty);
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.my_location), findsNothing);
  });

  testWidgets('trackpad following waits until the gesture ends', (
    tester,
  ) async {
    final seeks = <Duration>[];
    await showLyrics(tester, seeks);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(
      tester.getCenter(find.byType(LyricsDisplayWidget)),
    );
    await gesture.panZoomUpdate(
      tester.getCenter(find.byType(LyricsDisplayWidget)),
      pan: const Offset(0, -200),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    await gesture.panZoomEnd();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.my_location), findsNothing);
    expect(seeks, isEmpty);
  });

  const lyrics = LyricsList(
    structuredLyrics: <StructuredLyrics>[
      StructuredLyrics(
        synced: true,
        line: <LyricLine>[
          LyricLine(start: 1000, value: 'one'),
          LyricLine(start: 4000, value: 'two'),
          LyricLine(start: 9000, value: 'three'),
        ],
      ),
    ],
  );

  Duration at(int ms) =>
      lyricsActiveLinePosition(lyrics, Duration(milliseconds: ms));

  test('maps a position to the start of its active line', () {
    expect(at(0), const Duration(milliseconds: -1));
    expect(at(999), const Duration(milliseconds: -1));
    expect(at(1000), const Duration(seconds: 1));
    expect(at(3999), const Duration(seconds: 1));
    expect(at(4000), const Duration(seconds: 4));
    expect(at(120000), const Duration(seconds: 9));
  });

  test(
    'positions within one line are equal, so the widget does not rebuild',
    () {
      expect(at(4100), at(8900));
    },
  );

  test('unsynced or missing lyrics map to a constant', () {
    expect(
      lyricsActiveLinePosition(null, const Duration(seconds: 5)),
      const Duration(milliseconds: -1),
    );
    expect(
      lyricsActiveLinePosition(
        const LyricsList(value: 'plain text'),
        const Duration(seconds: 5),
      ),
      const Duration(milliseconds: -1),
    );
  });

  group('lyricsActiveLine (#1422)', () {
    final withGap = LyricsList(
      structuredLyrics: [
        StructuredLyrics(
          synced: true,
          line: [
            LyricLine(start: 1000, value: 'one'),
            LyricLine(start: 4000, value: '  '),
            LyricLine(start: 9000, value: 'three'),
          ],
        ),
      ],
    );
    LyricLine? line(int ms) =>
        lyricsActiveLine(withGap, Duration(milliseconds: ms));

    test('returns the line active at a position', () {
      expect(line(1000)?.value, 'one');
      expect(line(3999)?.value, 'one');
      expect(line(4000)?.value, '  ');
      expect(line(120000)?.value, 'three');
    });

    test(
      'is null before the first line and for unsynced or missing lyrics',
      () {
        expect(line(0), isNull);
        expect(line(999), isNull);
        expect(lyricsActiveLine(null, const Duration(seconds: 5)), isNull);
        expect(
          lyricsActiveLine(
            const LyricsList(value: 'plain text'),
            const Duration(seconds: 5),
          ),
          isNull,
        );
      },
    );

    test('lyricsAreSynced is true only when a line has a start', () {
      expect(lyricsAreSynced(withGap), isTrue);
      expect(lyricsAreSynced(null), isFalse);
      expect(lyricsAreSynced(const LyricsList(value: 'plain')), isFalse);
      expect(
        lyricsAreSynced(
          LyricsList(
            structuredLyrics: [
              StructuredLyrics(line: [LyricLine(value: 'no start')]),
            ],
          ),
        ),
        isFalse,
      );
    });
  });

  testWidgets('server plain lyrics (structured lines without start) show', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: LyricsDisplayWidget(
            lyrics: LyricsList(
              structuredLyrics: [
                StructuredLyrics(
                  synced: false,
                  line: [
                    LyricLine(value: 'First plain'),
                    LyricLine(value: ''),
                  ],
                ),
              ],
            ),
            currentPosition: Duration.zero,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('First plain'), findsOneWidget);
    expect(find.text('No Lyrics Available'), findsNothing);
  });

  group('follow position at the start of a song', () {
    LyricsList lyricsWith({String firstLine = 'Line 0'}) => LyricsList(
      structuredLyrics: [
        StructuredLyrics(
          synced: true,
          line: List.generate(
            40,
            (i) => LyricLine(
              start: i * 3000,
              value: i == 0 ? firstLine : 'Line $i',
            ),
          ),
        ),
      ],
    );

    Future<double> settledActiveY(
      WidgetTester tester,
      LyricsList lyrics,
      int line,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricsDisplayWidget(
              lyrics: lyrics,
              currentPosition: Duration(milliseconds: line * 3000),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getTopLeft(find.text('Line $line')).dy;
    }

    // Heights agree within 5 px: the first jump and the animated follow differ
    // by about 3 px (active font size), versus 40-140 px without the fix.
    //
    // The active line must rest at one height from the first line on. When the
    // list could not scroll far enough for the first lines (top padding smaller
    // than the follow alignment), the active line walked down the screen for
    // lines 0-2 and then slid back up once scrolling became possible.
    testWidgets('active line rests at the same height from line 0 on', (
      tester,
    ) async {
      final lyrics = lyricsWith();
      final reference = await settledActiveY(tester, lyrics, 10);
      for (final line in [0, 1, 2, 3, 4]) {
        expect(
          await settledActiveY(tester, lyrics, line),
          closeTo(reference, 5),
          reason: 'line $line',
        );
      }
    });

    testWidgets('seeking back to the start settles at the same height', (
      tester,
    ) async {
      final lyrics = lyricsWith();
      final reference = await settledActiveY(tester, lyrics, 10);
      Widget app(int ms) => MaterialApp(
        home: Scaffold(
          body: LyricsDisplayWidget(
            lyrics: lyrics,
            currentPosition: Duration(milliseconds: ms),
          ),
        ),
      );
      await tester.pumpWidget(app(0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Line 0')).dy, closeTo(reference, 5));
    });

    testWidgets('a blank first line does not change the resting height', (
      tester,
    ) async {
      final reference = await settledActiveY(tester, lyricsWith(), 10);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricsDisplayWidget(
              lyrics: lyricsWith(firstLine: ''),
              currentPosition: const Duration(seconds: 3),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Line 1')).dy, closeTo(reference, 5));
    });

    testWidgets('short lyrics rest at one height from line 0 on', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final shortLyrics = LyricsList(
        structuredLyrics: [
          StructuredLyrics(
            synced: true,
            line: List.generate(
              10,
              (i) => LyricLine(start: i * 3000, value: 'Line $i'),
            ),
          ),
        ],
      );
      final reference = await settledActiveY(tester, shortLyrics, 0);
      for (final line in [1, 2, 3]) {
        expect(
          await settledActiveY(tester, shortLyrics, line),
          closeTo(reference, 5),
          reason: 'line $line',
        );
      }
    });

    testWidgets('the last line rests at the same height as a middle line', (
      tester,
    ) async {
      final lyrics = lyricsWith();
      final reference = await settledActiveY(tester, lyrics, 20);
      expect(await settledActiveY(tester, lyrics, 39), closeTo(reference, 5));
    });

    testWidgets('following never moves away from the active line', (
      tester,
    ) async {
      final lyrics = lyricsWith();
      Widget app(int ms) => MaterialApp(
        home: Scaffold(
          body: LyricsDisplayWidget(
            lyrics: lyrics,
            currentPosition: Duration(milliseconds: ms),
          ),
        ),
      );
      await tester.pumpWidget(app(0));
      await tester.pumpAndSettle();
      final rest = tester.getTopLeft(find.text('Line 0')).dy;
      for (var line = 1; line <= 6; line++) {
        await tester.pumpWidget(app(line * 3000));
        var previous = double.infinity;
        for (var frame = 0; frame < 25; frame++) {
          final y = tester.getTopLeft(find.text('Line $line')).dy;
          // Only ever glides up toward the resting height, never past it.
          expect(y, lessThanOrEqualTo(previous + 0.5), reason: 'line $line');
          expect(y, greaterThanOrEqualTo(rest - 5), reason: 'line $line');
          previous = y;
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(previous, closeTo(rest, 5), reason: 'line $line');
      }
    });
  });

  group('reading width', () {
    const longLine =
        'A very long lyric line that keeps going and going and going so it '
        'has to wrap at the reading width on any wide pane we put it in';

    LyricsList synced() => LyricsList(
      structuredLyrics: [
        StructuredLyrics(
          synced: true,
          line: [LyricLine(start: 0, value: longLine)],
        ),
      ],
    );

    LyricsList plain() => const LyricsList(value: longLine);

    Future<Rect> pumpLyrics(
      WidgetTester tester,
      Size size,
      LyricsList lyrics, {
      TextDirection direction = TextDirection.ltr,
      double textScale = 1,
      String text = longLine,
    }) async {
      setAdaptiveTestViewport(tester, size);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Directionality(
            textDirection: direction,
            child: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(textScale),
              ),
              child: Scaffold(
                body: LyricsDisplayWidget(
                  lyrics: lyrics,
                  currentPosition: Duration.zero,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getRect(find.text(text));
    }

    for (final size in [const Size(1376, 1032), const Size(1440, 900)]) {
      for (final isSynced in [true, false]) {
        testWidgets('capped and centred at $size synced=$isSynced', (
          tester,
        ) async {
          final box = await pumpLyrics(
            tester,
            size,
            isSynced ? synced() : plain(),
          );
          expect(box.width, lessThanOrEqualTo(720));
          expect(box.center.dx, closeTo(size.width / 2, 0.5));
        });
      }
    }

    for (final isSynced in [true, false]) {
      testWidgets('a 600 px pane is not capped below its width: $isSynced', (
        tester,
      ) async {
        final box = await pumpLyrics(
          tester,
          const Size(600, 900),
          isSynced ? synced() : plain(),
        );
        // 6 % side padding (clamped to 20-56), the line fills the rest.
        final padding = (600 * 0.06).clamp(20.0, isSynced ? 48.0 : 56.0);
        expect(box.width, closeTo(600 - 2 * padding, 0.5));
      });
    }

    testWidgets('rtl lyrics stay capped and centred', (tester) async {
      const rtl =
          'سطر طويل من كلمات الأغنية يتكرر ويتكرر ويتكرر حتى يلتف '
          'عند عرض القراءة على أي لوحة عريضة نضع فيها هذا السطر الطويل جدا';
      final box = await pumpLyrics(
        tester,
        const Size(1376, 1032),
        const LyricsList(value: rtl),
        direction: TextDirection.rtl,
        text: rtl,
      );
      expect(box.width, lessThanOrEqualTo(720));
      expect(box.center.dx, closeTo(1376 / 2, 0.5));
    });

    testWidgets('200% text scale stays capped and centred', (tester) async {
      final box = await pumpLyrics(
        tester,
        const Size(1376, 1032),
        synced(),
        textScale: 2,
      );
      expect(box.width, lessThanOrEqualTo(720));
      expect(box.center.dx, closeTo(1376 / 2, 0.5));
    });

    testWidgets('no lyrics state still renders on a wide pane', (tester) async {
      await pumpLyrics(
        tester,
        const Size(1376, 1032),
        const LyricsList(),
        text: 'No Lyrics Available',
      );
      expect(find.text('No Lyrics Available'), findsOneWidget);
    });

    testWidgets('the side margins still tap to seek on a wide pane', (
      tester,
    ) async {
      final seeks = <Duration>[];
      setAdaptiveTestViewport(tester, const Size(1376, 1032));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricsDisplayWidget(
              lyrics: synced(),
              currentPosition: Duration.zero,
              onSeek: seeks.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box = tester.getRect(find.text(longLine));
      await tester.tapAt(Offset(box.left - 100, box.center.dy));
      expect(seeks, [Duration.zero]);
    });
  });

  // ---- N3 E9: lyrics ink and scroll. Literal 220/120, no lyricLine. ----
  LyricsList syncedLines(int n) => LyricsList(
    structuredLyrics: [
      StructuredLyrics(
        synced: true,
        line: List.generate(
          n,
          (i) => LyricLine(start: i * 1000, value: 'Line $i'),
        ),
      ),
    ],
  );
  late ColorScheme scheme;
  Future<ValueNotifier<Duration>> pumpInk(
    WidgetTester tester, {
    int lines = 4,
    int active = 1,
    bool reduced = false,
  }) async {
    if (reduced) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    setAdaptiveTestViewport(tester, const Size(390, 700));
    final position = ValueNotifier<Duration>(Duration(seconds: active));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(),
        home: Scaffold(
          body: ValueListenableBuilder<Duration>(
            valueListenable: position,
            builder: (context, p, _) {
              scheme = Theme.of(context).colorScheme;
              return LyricsDisplayWidget(
                lyrics: syncedLines(lines),
                currentPosition: p,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return position;
  }

  TextStyle styleOf(WidgetTester t, int i) => t
      .widget<AnimatedDefaultTextStyle>(
        find
            .ancestor(
              of: find.text('Line $i'),
              matching: find.byType(AnimatedDefaultTextStyle),
            )
            .first,
      )
      .style;
  Color inkOf(WidgetTester t, int i) =>
      DefaultTextStyle.of(t.element(find.text('Line $i'))).style.color!;

  testWidgets('N3 synced lines: one size, one weight, ink by index', (
    tester,
  ) async {
    await pumpInk(tester);
    final sizes = {for (var i = 0; i < 4; i++) styleOf(tester, i).fontSize};
    final weights = {for (var i = 0; i < 4; i++) styleOf(tester, i).fontWeight};
    expect(sizes, hasLength(1));
    expect(weights, {FontWeight.w600});
    expect(styleOf(tester, 0).color, scheme.onSurface.withValues(alpha: 0.5));
    expect(styleOf(tester, 1).color, scheme.primary);
    expect(styleOf(tester, 2).color, scheme.onSurface.withValues(alpha: 0.62));
    expect(styleOf(tester, 3).color, scheme.onSurface.withValues(alpha: 0.62));
  });

  testWidgets('N3 moving the active line does not reflow', (tester) async {
    final position = await pumpInk(tester);
    final heights = [
      for (var i = 0; i < 4; i++) tester.getSize(find.text('Line $i')).height,
    ];
    position.value = const Duration(seconds: 2);
    await tester.pumpAndSettle();
    expect([
      for (var i = 0; i < 4; i++) tester.getSize(find.text('Line $i')).height,
    ], heights);
  });

  for (final reduced in <bool>[false, true]) {
    testWidgets('N3 ink eases from active to past: reduced=$reduced', (
      tester,
    ) async {
      final position = await pumpInk(tester, reduced: reduced);
      final past = scheme.onSurface.withValues(alpha: 0.5);
      position.value = const Duration(seconds: 2);
      await tester.pump();
      if (reduced) {
        // lyricLine is zero under Reduce Motion: the ink is at its end
        // value right after one pump, never a mid colour.
        expect(inkOf(tester, 1), past);
        return;
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      expect(inkOf(tester, 1), isNot(scheme.primary));
      expect(inkOf(tester, 1), isNot(past));
      await tester.pump(const Duration(milliseconds: 110));
      expect(inkOf(tester, 1), past);
    });
  }

  for (final reduced in <bool>[false, true]) {
    testWidgets('N3 lyric scroll: reduced=$reduced jumps, else animates 300', (
      tester,
    ) async {
      final position = await pumpInk(
        tester,
        lines: 70,
        active: 10,
        reduced: reduced,
      );
      position.value = const Duration(seconds: 11);
      await tester.pump();
      await tester.pump();
      final early = tester.getTopLeft(find.text('Line 11')).dy;
      await tester.pump(const Duration(milliseconds: 150));
      final mid = tester.getTopLeft(find.text('Line 11')).dy;
      await tester.pumpAndSettle();
      final rest = tester.getTopLeft(find.text('Line 11')).dy;
      if (reduced) {
        expect(early, closeTo(rest, 0.5), reason: 'jumped at once');
      } else {
        expect(mid, isNot(closeTo(rest, 0.5)), reason: 'still moving at 150');
      }
    });
  }

  // Pin (no tag): past and upcoming ink reach 3:1 over the Light surface.
  test('N3 lyric ink contrast in Light', () {
    final s = ThemeData().colorScheme;
    double ratio(Color a, Color b) {
      final l1 = a.computeLuminance(), l2 = b.computeLuminance();
      return (l1 > l2 ? l1 + 0.05 : l2 + 0.05) /
          (l1 > l2 ? l2 + 0.05 : l1 + 0.05);
    }

    for (final alpha in <double>[0.5, 0.62]) {
      final ink = Color.alphaBlend(
        s.onSurface.withValues(alpha: alpha),
        s.surface,
      );
      expect(
        ratio(ink, s.surface),
        greaterThanOrEqualTo(3),
        reason: 'alpha $alpha',
      );
    }
  });
  // ---- N5c L1: the desktop stage's lyrics style. Without one, N3 above. ----
  const stage = LyricsStageStyle(
    currentSize: 36,
    currentHeight: 44,
    lineSize: 24,
    lineHeight: 34,
    gap: 16,
    maxWidth: 520,
    followAlignment: 0.45,
  );
  const paneH = 640.0;
  Future<ValueNotifier<Duration>> pumpStage(
    WidgetTester tester, {
    LyricsList? lyrics,
    LyricsStageStyle style = stage,
    bool reduced = false,
  }) async {
    if (reduced) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    setAdaptiveTestViewport(tester, const Size(1040, 800));
    final position = ValueNotifier<Duration>(const Duration(seconds: 10));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 520,
              height: paneH,
              child: ValueListenableBuilder<Duration>(
                valueListenable: position,
                builder: (context, p, _) {
                  scheme = Theme.of(context).colorScheme;
                  return LyricsDisplayWidget(
                    lyrics: lyrics ?? syncedLines(70),
                    currentPosition: p,
                    stageStyle: style,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return position;
  }

  testWidgets('N5c stage style: current line w700 at currentSize, onSurface', (
    tester,
  ) async {
    await pumpStage(tester);
    final current = styleOf(tester, 10);
    expect(current.fontWeight, FontWeight.w700);
    expect(current.fontSize, 36);
    expect(current.color, scheme.onSurface);
    final other = styleOf(tester, 11);
    expect(other.fontWeight, FontWeight.w600);
    expect(other.fontSize, 24);
  });

  testWidgets('N5c stage style: ink falls off over five lines', (tester) async {
    await pumpStage(tester);
    double alpha(int i) => inkOf(tester, i).a;
    expect(alpha(9), closeTo(0.5, 0.01));
    expect(alpha(5), closeTo(0.14, 0.01));
    expect(alpha(11), closeTo(0.36, 0.01));
    expect(alpha(15), closeTo(0.10, 0.01));
    // Past the fifth line the falloff holds at its end.
    expect(LyricsStageStyle.alphaAt(stage.futureAlpha, 9), closeTo(0.10, 1e-9));
    expect(inkOf(tester, 9).withValues(alpha: 1), scheme.onSurface);
  });

  testWidgets('N5c stage style: start-aligned, capped at maxWidth', (
    tester,
  ) async {
    await pumpStage(tester);
    expect(
      tester.widget<Text>(find.text('Line 10')).textAlign,
      TextAlign.start,
    );
    // No 6% inset: the text starts at the pane's left edge.
    expect(tester.getTopLeft(find.text('Line 10')).dx, 0);
  });

  testWidgets('N5c stage style: the current line rests at followAlignment', (
    tester,
  ) async {
    final position = await pumpStage(tester);
    double topOf(int i) => tester
        .getTopLeft(
          find
              .ancestor(
                of: find.text('Line $i'),
                matching: find.byType(InkWell),
              )
              .first,
        )
        .dy;
    expect(topOf(10), closeTo(0.45 * paneH, 4));
    position.value = const Duration(seconds: 12);
    await tester.pumpAndSettle();
    expect(topOf(12), closeTo(0.45 * paneH, 4));
  });

  testWidgets('N5c stage style: a new pane height or follow alignment '
      'puts the current line back at its resting spot', (tester) async {
    final height = ValueNotifier<double>(paneH);
    final align = ValueNotifier<double>(0.45);
    setAdaptiveTestViewport(tester, const Size(1040, 900));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[height, align]),
              builder: (context, _) => SizedBox(
                width: 520,
                height: height.value,
                child: LyricsDisplayWidget(
                  lyrics: syncedLines(70),
                  currentPosition: const Duration(seconds: 10),
                  stageStyle: LyricsStageStyle(
                    currentSize: stage.currentSize,
                    currentHeight: stage.currentHeight,
                    lineSize: stage.lineSize,
                    lineHeight: stage.lineHeight,
                    gap: stage.gap,
                    maxWidth: stage.maxWidth,
                    followAlignment: align.value,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double topOf(int i) => tester
        .getTopLeft(
          find
              .ancestor(
                of: find.text('Line $i'),
                matching: find.byType(InkWell),
              )
              .first,
        )
        .dy;
    expect(topOf(10), closeTo(0.45 * paneH, 4));
    height.value = 420;
    await tester.pumpAndSettle();
    expect(topOf(10), closeTo(0.45 * 420, 4), reason: 'pane height');
    align.value = 0.3;
    await tester.pumpAndSettle();
    expect(topOf(10), closeTo(0.3 * 420, 4), reason: 'follow alignment');
  });

  testWidgets('N5c stage style: reduced motion has no ink animation', (
    tester,
  ) async {
    await pumpStage(tester, reduced: true);
    final animated = tester.widget<AnimatedDefaultTextStyle>(
      find
          .ancestor(
            of: find.text('Line 10'),
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );
    expect(animated.duration, Duration.zero);
  });

  testWidgets('N5c stage style: unsynced lyrics are start-aligned plain text', (
    tester,
  ) async {
    await pumpStage(
      tester,
      lyrics: LyricsList(value: 'first words\nsecond words'),
    );
    final text = tester.widget<Text>(find.textContaining('first words'));
    expect(text.textAlign, TextAlign.start);
    expect(text.style!.fontSize, 24);
    expect(text.style!.color!.a, closeTo(0.72, 0.01));
    expect(tester.getTopLeft(find.textContaining('first words')).dx, 0);
  });
}
