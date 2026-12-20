import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/theme/navis_theme.dart';

// Four short names: the test font (Ahem) is one em wide per glyph, so real
// names would wrap in an 84 dp slot; the height is what the fit tests pin.
const _labels = <String>['Home', 'Mix', 'Find', 'More'];

Future<void> _pump(
  WidgetTester tester, {
  required NavBarStyle? style,
  String shape = 'rounded',
  bool iconsOnly = false,
  bool merged = false,
  double textScale = 1.0,
  TextDirection direction = TextDirection.ltr,
  Size size = const Size(360, 800),
  double bottomInset = 24,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(bottom: bottomInset);
  tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildDarkTheme(defaultColorSchemeSeedColor),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(
        extendBody: true,
        body: const SizedBox.expand(),
        bottomNavigationBar: ShellNavBar(
          style: style,
          shape: shape,
          iconsOnly: iconsOnly,
          merged: merged,
          selectedIndex: 1,
          onSelected: (_) {},
          destinations: <NavigationDestination>[
            for (final l in _labels)
              NavigationDestination(icon: const Icon(Icons.home), label: l),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (merged, height) in <(bool, double)>[(false, 52), (true, 48)]) {
    testWidgets('capsule Icons Only (merged: $merged): $height dp bar, dot, '
        'no labels, labels kept as semantics', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        style: NavBarStyle.capsule,
        iconsOnly: true,
        merged: merged,
      );
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysHide);
      expect(bar.height, height);
      expect(tester.getSize(find.byType(NavigationBar)).height, height);
      // The selected tab carries the dot.
      expect(
        find.byKey(const ValueKey<String>('navIconOnlyDot')),
        findsOneWidget,
      );
      for (final l in _labels) {
        expect(find.bySemanticsLabel(RegExp(l)), findsWidgets);
      }
      handle.dispose();
    });
  }

  for (final (style, behavior, height)
      in <(NavBarStyle, NavigationDestinationLabelBehavior, double)>[
        (
          NavBarStyle.iconOnly,
          NavigationDestinationLabelBehavior.alwaysHide,
          48,
        ),
        (NavBarStyle.slim, NavigationDestinationLabelBehavior.alwaysShow, 64),
        (
          NavBarStyle.capsule,
          NavigationDestinationLabelBehavior.alwaysShow,
          64,
        ),
      ]) {
    testWidgets('$style: one NavigationBar, $behavior, slot at 24 inset', (
      tester,
    ) async {
      await _pump(tester, style: style);
      expect(find.byType(NavigationBar), findsOneWidget);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.labelBehavior, behavior);
      // Full-width bars carry the system inset themselves.
      expect(
        tester.getSize(find.byType(NavigationBar)).height,
        style == NavBarStyle.capsule ? height : height + 24,
      );
      // The scaffold's measured bar is the geometry's slot.
      expect(
        tester.getSize(find.byType(ShellNavBar)).height,
        navBarGeometry(style, gestureInset: 24).slotHeight,
      );
      expect(
        find.byKey(const ValueKey<String>('navIconOnlyDot')),
        style == NavBarStyle.iconOnly ? findsOneWidget : findsNothing,
      );
      // Slim and Capsule label every tab; Icon Only keeps the name as a tooltip.
      if (style != NavBarStyle.iconOnly) {
        for (final l in _labels) {
          expect(find.text(l), findsOneWidget);
        }
      } else {
        expect(find.byType(Tooltip), findsNWidgets(_labels.length));
      }
    });
  }

  testWidgets('capsule floats 12 from the sides and 8 + inset above the edge', (
    tester,
  ) async {
    await _pump(tester, style: NavBarStyle.capsule);
    final r = tester.getRect(find.byType(NavigationBar));
    expect(r.left, 12);
    expect(r.right, 360 - 12);
    expect(r.bottom, 800 - 8 - 24);
    expect(r.height, 64);
  });

  testWidgets('slim and icon only are full width and end under the inset', (
    tester,
  ) async {
    for (final style in <NavBarStyle>[NavBarStyle.slim, NavBarStyle.iconOnly]) {
      await _pump(tester, style: style);
      final r = tester.getRect(find.byType(NavigationBar));
      expect((r.left, r.right), (0.0, 360.0));
      expect(r.bottom, 800, reason: '$style');
    }
  });

  testWidgets(
    'null style keeps the tablet bar: default height, selected label',
    (tester) async {
      await _pump(tester, style: null);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(
        bar.labelBehavior,
        NavigationDestinationLabelBehavior.onlyShowSelected,
      );
      expect(tester.getSize(find.byType(NavigationBar)).height, 80 + 24);
    },
  );

  for (final scale in <double>[1.0, 1.3]) {
    testWidgets('capsule at 360 dp, text x$scale: all labels, no overflow', (
      tester,
    ) async {
      await _pump(tester, style: NavBarStyle.capsule, textScale: scale);
      expect(tester.takeException(), isNull);
      final bar = tester.getRect(find.byType(NavigationBar));
      for (final l in _labels) {
        // The glyph boxes, not the Text widget: the selected label's box is
        // stretched to its slot.
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(l), matching: find.byType(RichText)),
        );
        for (final box in paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: l.length),
        )) {
          final r = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
          expect(
            bar.contains(r.topLeft) && bar.contains(r.bottomRight),
            isTrue,
            reason: '$l $r in $bar',
          );
        }
      }
    });
  }

  testWidgets('RTL mirrors the tab order', (tester) async {
    await _pump(
      tester,
      style: NavBarStyle.capsule,
      direction: TextDirection.rtl,
    );
    expect(
      tester.getCenter(find.text('Home')).dx,
      greaterThan(tester.getCenter(find.text('More')).dx),
    );
  });

  testWidgets('capsule corners follow Floating Shape', (tester) async {
    for (final (shape, radius) in <(String, double)>[
      ('square', 8),
      ('rounded', 16),
      ('circle', 32),
    ]) {
      await _pump(tester, style: NavBarStyle.capsule, shape: shape);
      final card = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(ShellNavBar),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(
        (card.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(radius),
        reason: shape,
      );
    }
  });

  for (final style in NavBarStyle.values) {
    testWidgets('${style.name} golden', (tester) async {
      await _pump(
        tester,
        style: style,
        size: const Size(390, 140),
        bottomInset: 0,
      );
      await expectLater(
        find.byType(Scaffold),
        matchesGoldenFile('goldens/shell_nav_bar_${style.name}.png'),
      );
    });
  }
}
