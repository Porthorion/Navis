import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';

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

    test('floating card is 64 tall with 12/4/8 margins in a 76 slot', () {
      final g = miniDockGeometry(MiniDockStyle.floating);
      expect(
        (g.cardHeight, g.coverExtent, g.side, g.top, g.bottom, g.slotHeight),
        (64.0, 48.0, 12.0, 4.0, 8.0, 76.0),
      );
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
}
