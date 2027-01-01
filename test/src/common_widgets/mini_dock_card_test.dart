import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';

void main() {
  group('miniDockGeometry', () {
    test('docked is the unchanged 64 px strip and ignores the floor', () {
      for (final floor in [0.0, 24.0]) {
        final g = miniDockGeometry(MiniDockStyle.docked, gestureFloor: floor);
        expect(
          (g.cardHeight, g.coverExtent, g.side, g.top, g.bottom, g.slotHeight),
          (64.0, 48.0, 0.0, 0.0, 0.0, 64.0),
        );
      }
    });

    test('compact card is 56 tall with a 40 cover in a 68 slot', () {
      final g = miniDockGeometry(MiniDockStyle.compact);
      expect(
        (g.cardHeight, g.coverExtent, g.side, g.top, g.bottom, g.slotHeight),
        (56.0, 40.0, 12.0, 4.0, 8.0, 68.0),
      );
    });

    test('a gesture floor of 24 lifts the cards and grows the slot', () {
      final floating = miniDockGeometry(
        MiniDockStyle.floating,
        gestureFloor: 24,
      );
      expect((floating.bottom, floating.slotHeight), (24.0, 92.0));
      final compact = miniDockGeometry(MiniDockStyle.compact, gestureFloor: 24);
      expect((compact.bottom, compact.slotHeight), (24.0, 84.0));
      // A floor below the 8 px minimum margin changes nothing.
      expect(
        miniDockGeometry(MiniDockStyle.floating, gestureFloor: 4).bottom,
        8.0,
      );
    });
  });

  group('miniDockGeometry with a paneWidth (tablet)', () {
    List<double> row(MiniDockGeometry g) => [
      g.cardHeight,
      g.coverExtent,
      g.side,
      g.top,
      g.bottom,
      g.slotHeight,
    ];

    test('floating is 72 tall with a 56 cover, 4/16 margins, 92 slot', () {
      expect(row(miniDockGeometry(MiniDockStyle.floating, paneWidth: 600)), [
        72,
        56,
        24,
        4,
        16,
        92,
      ]);
    });

    test('compact keeps 56 / 40 with 4/16 margins, 76 slot', () {
      expect(row(miniDockGeometry(MiniDockStyle.compact, paneWidth: 600)), [
        56,
        40,
        24,
        4,
        16,
        76,
      ]);
    });

    test('side is 24 up to 808, then centres a 760 card', () {
      double side(double w) =>
          miniDockGeometry(MiniDockStyle.floating, paneWidth: w).side;
      expect(side(600), 24);
      expect(side(808), 24);
      expect(side(834), 37);
      expect(side(1296), 268);
    });

    test('the gesture floor lifts past 16 only', () {
      final low = miniDockGeometry(
        MiniDockStyle.floating,
        paneWidth: 834,
        gestureFloor: 8,
      );
      expect((low.bottom, low.slotHeight), (16.0, 92.0));
      final high = miniDockGeometry(
        MiniDockStyle.floating,
        paneWidth: 834,
        gestureFloor: 24,
      );
      expect((high.bottom, high.slotHeight), (24.0, 100.0));
    });

    test('docked ignores the pane width', () {
      expect(row(miniDockGeometry(MiniDockStyle.docked, paneWidth: 834)), [
        64,
        48,
        0,
        0,
        0,
        64,
      ]);
    });

    test('a null paneWidth is the unchanged phone geometry', () {
      expect(row(miniDockGeometry(MiniDockStyle.floating)), [
        64,
        48,
        12,
        4,
        8,
        76,
      ]);
    });
  });

  group('miniDockCardRadius is the art radius plus the 8 px inset', () {
    test('floating (48 px cover)', () {
      expect(miniDockCardRadius('square', 48), 8);
      expect(miniDockCardRadius('rounded', 48), 16);
      expect(miniDockCardRadius('circle', 48), 32);
    });

    test('compact (40 px cover)', () {
      expect(miniDockCardRadius('square', 40), 8);
      expect(miniDockCardRadius('rounded', 40), 16);
      expect(miniDockCardRadius('circle', 40), 28);
    });

    test('an unknown shape takes the rounded branch', () {
      expect(miniDockCardRadius('hexagon', 48), 16);
    });
  });

  test('fromKey parses names exactly and falls back to floating', () {
    expect(MiniDockStyle.fromKey('compact'), MiniDockStyle.compact);
    expect(MiniDockStyle.fromKey('docked'), MiniDockStyle.docked);
    expect(MiniDockStyle.fromKey('Floating'), MiniDockStyle.floating);
    expect(MiniDockStyle.fromKey('Compact'), MiniDockStyle.floating);
    expect(MiniDockStyle.fromKey('bar'), MiniDockStyle.floating);
    expect(MiniDockStyle.fromKey('dockedCompact'), MiniDockStyle.floating);
  });

  test('isDocked and isCompact cover all three keys', () {
    final table = {
      MiniDockStyle.floating: (false, false),
      MiniDockStyle.compact: (false, true),
      MiniDockStyle.docked: (true, false),
    };
    expect(table.keys, unorderedEquals(MiniDockStyle.values));
    for (final MapEntry(key: style, value: (docked, compact))
        in table.entries) {
      expect((style.isDocked, style.isCompact), (docked, compact));
    }
  });

  testWidgets('MiniDockCard clips its child to the radius', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MiniDockCard(
            radius: 16,
            child: const SizedBox(width: 100, height: 64),
          ),
        ),
      ),
    );
    final material = tester.widget<Material>(
      find.descendant(
        of: find.byType(MiniDockCard),
        matching: find.byType(Material),
      ),
    );
    expect(material.clipBehavior, Clip.antiAlias);
    expect(
      (material.shape! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(16),
    );
  });

  testWidgets('the OLED card is raised off the black page in every style', (
    tester,
  ) async {
    for (final style in NavisColorStyle.values) {
      for (final (mode, theme) in [
        ('oled', buildOledTheme(const Color(0xFF009688), style: style)),
        ('dark', buildDarkTheme(const Color(0xFF009688), style: style)),
        ('light', buildLightTheme(const Color(0xFF009688), style: style)),
      ]) {
        late Color fill;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            themeAnimationDuration: Duration.zero,
            home: Builder(
              builder: (context) {
                fill = miniDockFill(context);
                return const SizedBox();
              },
            ),
          ),
        );
        final cs = theme.colorScheme;
        expect(
          fill,
          mode == 'oled' ? cs.surfaceContainerHighest : cs.surfaceContainerHigh,
          reason: '$mode ${style.name}',
        );
        if (mode == 'oled') {
          expect(fill, isNot(cs.surface), reason: 'OLED ${style.name}');
          expect(fill.computeLuminance(), greaterThan(0), reason: style.name);
        }
      }
    }
  });

  group('MiniProgressStyle', () {
    test('fromKey reads the stored keys and falls back to ring', () {
      expect(MiniProgressStyle.fromKey('ring'), MiniProgressStyle.ring);
      expect(MiniProgressStyle.fromKey('edgeLine'), MiniProgressStyle.edgeLine);
      expect(MiniProgressStyle.fromKey('fill'), MiniProgressStyle.fill);
      expect(
        MiniProgressStyle.fromKey('coverRing'),
        MiniProgressStyle.coverRing,
      );
      expect(MiniProgressStyle.fromKey('off'), MiniProgressStyle.off);
      expect(MiniProgressStyle.fromKey('Ring'), MiniProgressStyle.ring);
      expect(MiniProgressStyle.fromKey('bar'), MiniProgressStyle.ring);
    });

    test('miniProgressFraction clamps and guards a zero duration', () {
      const s = Duration(seconds: 1);
      expect(miniProgressFraction(Duration.zero, Duration.zero), 0);
      expect(miniProgressFraction(s * 30, Duration.zero), 0);
      expect(miniProgressFraction(s * 90, s * 180), 0.5);
      expect(miniProgressFraction(s * 200, s * 180), 1);
      expect(miniProgressFraction(-s, s * 180), 0);
    });
  });

  group('miniProgressRingPath', () {
    test('starts at the top centre; a circle box is 2 pi r long', () {
      const r = 26.75;
      final box = const Rect.fromLTWH(
        0,
        0,
        2 * r,
        2 * r,
      ).shift(const Offset(1.25, 1.25));
      final path = miniProgressRingPath(box, r);
      final metric = path.computeMetrics().first;
      final start = metric.getTangentForOffset(0)!.position;
      expect(start.dx, closeTo(box.center.dx, 1e-6));
      expect(start.dy, closeTo(1.25, 1e-6));
      expect(
        metric.length,
        closeTo(2 * 3.141592653589793 * r, 2 * 3.141592653589793 * r * 0.01),
      );
      // Clockwise: a quarter in, the path is at the right-hand extreme.
      final quarter = metric.getTangentForOffset(metric.length / 4)!.position;
      expect(quarter.dx, closeTo(box.right, 0.05));
    });

    test('a rounded square is shorter than the box perimeter', () {
      const box = Rect.fromLTWH(0, 0, 100, 100);
      final length = miniProgressRingPath(
        box,
        3.75,
      ).computeMetrics().first.length;
      expect(length, closeTo(400 - 8 * 3.75 + 2 * 3.141592653589793 * 3.75, 1));
    });
  });

  group('progress painters', () {
    final key = GlobalKey();
    Future<RenderObject> pump(
      WidgetTester tester,
      CustomPainter painter,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: CustomPaint(
              key: key,
              size: const Size(366, 64),
              painter: painter,
            ),
          ),
        ),
      );
      return tester.renderObject(find.byKey(key));
    }

    testWidgets('the ring paints only its track at 0, track + arc above', (
      tester,
    ) async {
      var box = await pump(
        tester,
        const MiniProgressRingPainter(
          value: 0,
          cornerRadius: 30,
          track: Color(0xFF111111),
          color: Color(0xFF222222),
        ),
      );
      expect(box, paints..path(color: const Color(0xFF111111)));
      expect(
        box,
        isNot(
          paints
            ..path()
            ..path(),
        ),
      );
      box = await pump(
        tester,
        const MiniProgressRingPainter(
          value: 0.42,
          cornerRadius: 30,
          track: Color(0xFF111111),
          color: Color(0xFF222222),
        ),
      );
      expect(
        box,
        paints
          ..path(color: const Color(0xFF111111))
          ..path(color: const Color(0xFF222222)),
      );
    });

    test('painters repaint only when a field changes', () {
      const a = MiniProgressRingPainter(
        value: 0.1,
        cornerRadius: 30,
        track: Color(0xFF111111),
        color: Color(0xFF222222),
      );
      expect(a.shouldRepaint(a), isFalse);
      expect(
        a.shouldRepaint(
          const MiniProgressRingPainter(
            value: 0.2,
            cornerRadius: 30,
            track: Color(0xFF111111),
            color: Color(0xFF222222),
          ),
        ),
        isTrue,
      );
    });

    testWidgets('fill grows from the left in LTR with a 2 px edge', (
      tester,
    ) async {
      final box = await pump(
        tester,
        const MiniProgressFillPainter(
          value: 0.42,
          color: Color(0xFF111111),
          edge: Color(0xFF222222),
          textDirection: TextDirection.ltr,
        ),
      );
      expect(
        box,
        paints
          ..rect(
            rect: const Rect.fromLTWH(0, 0, 366 * 0.42, 64),
            color: const Color(0xFF111111),
          )
          ..rect(
            rect: Rect.fromLTWH(366 * 0.42 - 2, 0, 2, 64),
            color: const Color(0xFF222222),
          ),
      );
    });

    testWidgets('fill grows from the right in RTL', (tester) async {
      final box = await pump(
        tester,
        const MiniProgressFillPainter(
          value: 0.42,
          color: Color(0xFF111111),
          edge: Color(0xFF222222),
          textDirection: TextDirection.rtl,
        ),
      );
      expect(
        box,
        paints
          ..rect(
            rect: Rect.fromLTWH(366 - 366 * 0.42, 0, 366 * 0.42, 64),
            color: const Color(0xFF111111),
          )
          ..rect(
            rect: Rect.fromLTWH(366 - 366 * 0.42, 0, 2, 64),
            color: const Color(0xFF222222),
          ),
      );
    });
  });

  testWidgets('Fill keeps the title and artist line readable in every style', (
    tester,
  ) async {
    double ratio(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    // The mini player draws the title in onSurface and the artist in
    // onSurface @0.6 (`_miniPlayerTrackText`), over the card or the tint.
    final failures = <String>[];
    for (final seed in const [
      Color(0xFF009688),
      Color(0xFFD32F2F),
      Color(0xFFFFC107),
      Color(0xFF3F51B5),
    ]) {
      for (final style in const [
        NavisColorStyle.neutral,
        NavisColorStyle.pastel,
        NavisColorStyle.immersive,
        NavisColorStyle.night,
      ]) {
        final themes = <String, ThemeData>{
          'light': buildLightTheme(seed, style: style),
          'dark': buildDarkTheme(seed, style: style),
          'oled': buildOledTheme(seed, style: style),
        };
        for (final MapEntry(key: mode, value: theme) in themes.entries) {
          final cs = theme.colorScheme;
          late Color card;
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: Builder(
                builder: (context) {
                  card = miniDockFill(context);
                  return const SizedBox();
                },
              ),
            ),
          );
          final tinted = Color.alphaBlend(
            cs.primary.withValues(
              alpha: miniProgressFillAlpha(theme.brightness),
            ),
            card,
          );
          double artist(Color bg) => ratio(
            Color.alphaBlend(cs.onSurface.withValues(alpha: 0.6), bg),
            bg,
          );
          final title = ratio(cs.onSurface, tinted);
          if (title < 4.5) {
            failures.add('$mode ${style.name} $seed title: $title');
          }
          final base = artist(card);
          final fill = artist(tinted);
          // Keep 4.5 where it holds today; where the card is already below
          // it (Light), Fill may cost at most 0.15.
          final floor = base >= 4.5 ? 4.5 : base - 0.15;
          if (fill < floor) {
            failures.add('$mode ${style.name} $seed artist: $fill < $floor');
          }
        }
      }
    }
    expect(failures, isEmpty);
  });

  group('MiniDockSeam', () {
    Future<Material> pumpCard(
      WidgetTester tester, {
      required bool merged,
      bool oled = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MiniDockSeam(
            merged: merged,
            child: const Center(
              child: MiniDockCard(
                radius: 20,
                child: SizedBox(width: 80, height: 40),
              ),
            ),
          ),
        ),
      );
      return tester.widget<Material>(
        find
            .descendant(
              of: find.byType(MiniDockCard),
              matching: find.byType(Material),
            )
            .first,
      );
    }

    testWidgets('merged: transparent, no shadow, no ring, same shape', (
      tester,
    ) async {
      final merged = await pumpCard(tester, merged: true);
      expect(merged.type, MaterialType.transparency);
      expect(merged.elevation, 0);
      final shape = merged.shape! as RoundedRectangleBorder;
      expect(shape.side, BorderSide.none);
      expect(shape.borderRadius, BorderRadius.circular(20));
      expect(merged.clipBehavior, Clip.antiAlias);
    });

    testWidgets('not merged (and no seam): the raised card', (tester) async {
      final plain = await pumpCard(tester, merged: false);
      expect(plain.type, MaterialType.canvas);
      expect(plain.elevation, 3);
      expect(plain.color, isNotNull);
    });
  });

  // #1880: flat panels are outlined instead of lifted, like the notice card.
  for (final (name, flat, areas) in <(String, bool, FlatAreas)>[
    ('off', false, const FlatAreas()),
    ('surfaces off', true, const FlatAreas(surfaces: false)),
    ('all', true, const FlatAreas()),
  ]) {
    for (final build in [buildLightTheme, buildDarkTheme, buildOledTheme]) {
      testWidgets('Flat $name $build: dock card outline and halo', (
        tester,
      ) async {
        final theme = build(Colors.blue, flat: flat, flatAreas: areas);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const DockFieldCard(field: SizedBox(height: 48)),
          ),
        );
        final gone = flat && areas.surfaces;
        final halo = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey<String>('dockFieldHalo')),
        );
        expect(
          (halo.decoration as BoxDecoration).boxShadow,
          gone ? isEmpty : hasLength(1),
        );
        final card = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(MiniDockCard),
                matching: find.byType(Material),
              )
              .first,
        );
        final side = (card.shape! as RoundedRectangleBorder).side;
        final outline = theme.colorScheme.outlineVariant;
        if (gone) {
          expect(side.color, outline);
        } else if (build == buildOledTheme) {
          expect(side.color, outline.withValues(alpha: 0.5));
        } else {
          expect(side, BorderSide.none);
        }
      });
    }
  }
}
