import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/theme/navis_theme.dart';

// Four short names: the test font (Ahem) is one em wide per glyph, so real
// names would wrap in an 84 dp slot; the height is what the fit tests pin.
const _labels = <String>['Home', 'Mix', 'Find', 'More'];

const _shot = ValueKey<String>('navShot');

/// The bar's own pixels: ink is drawn on it, tooltips are not.
Future<Uint8List> _pixels(WidgetTester tester) async =>
    (await tester.runAsync(() async {
      final image = await tester
          .renderObject<RenderRepaintBoundary>(find.byKey(_shot))
          .toImage();
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;

Future<void> _pump(
  WidgetTester tester, {
  required NavBarStyle? style,
  String shape = 'rounded',
  String labels = 'labels',
  bool merged = false,
  double textScale = 1.0,
  TextDirection direction = TextDirection.ltr,
  Size size = const Size(360, 800),
  double bottomInset = 24,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(bottom: bottomInset);
  tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? buildDarkTheme(defaultColorSchemeSeedColor),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(
        extendBody: true,
        body: const SizedBox.expand(),
        bottomNavigationBar: RepaintBoundary(
          key: _shot,
          child: ShellNavBar(
            style: style,
            shape: shape,
            labels: labels,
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
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final style in NavBarStyle.values) {
    for (final (merged, height) in <(bool, double)>[
      if (style == NavBarStyle.floating) (false, 52) else (false, 48),
      if (style == NavBarStyle.floating) (true, 48),
    ]) {
      testWidgets('${style.name} Icon Only (merged: $merged): $height dp bar, '
          'dot, no labels, labels kept as semantics', (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, style: style, labels: 'icons', merged: merged);
        final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
        expect(
          bar.labelBehavior,
          NavigationDestinationLabelBehavior.alwaysHide,
        );
        expect(bar.height, height);
        // Docked carries the system inset itself.
        expect(
          tester.getSize(find.byType(NavigationBar)).height,
          style == NavBarStyle.floating ? height : height + 24,
        );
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
  }

  for (final (style, mode, behavior, height)
      in <(NavBarStyle, String, NavigationDestinationLabelBehavior, double)>[
        (
          NavBarStyle.docked,
          'labels',
          NavigationDestinationLabelBehavior.alwaysShow,
          56,
        ),
        (
          NavBarStyle.docked,
          'classic',
          NavigationDestinationLabelBehavior.onlyShowSelected,
          56,
        ),
        (
          NavBarStyle.floating,
          'labels',
          NavigationDestinationLabelBehavior.alwaysShow,
          64,
        ),
        (
          NavBarStyle.floating,
          'classic',
          NavigationDestinationLabelBehavior.onlyShowSelected,
          64,
        ),
      ]) {
    testWidgets('${style.name} $mode: one NavigationBar, $behavior, '
        'slot at 24 inset', (tester) async {
      await _pump(tester, style: style, labels: mode);
      expect(find.byType(NavigationBar), findsOneWidget);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.labelBehavior, behavior);
      expect(bar.height, height);
      // Docked carries the system inset itself.
      expect(
        tester.getSize(find.byType(NavigationBar)).height,
        style == NavBarStyle.floating ? height : height + 24,
      );
      // The scaffold's measured bar is the geometry's slot.
      expect(
        tester.getSize(find.byType(ShellNavBar)).height,
        navBarGeometry(style, gestureInset: 24).slotHeight,
      );
      expect(
        find.byKey(const ValueKey<String>('navIconOnlyDot')),
        findsNothing,
      );
      if (mode == 'labels') {
        for (final l in _labels) {
          expect(find.text(l), findsOneWidget);
        }
      } else {
        // Classic: only the current page shows its label; the others are
        // faded out (kept for semantics).
        double opacityOf(String l) => tester
            .widget<FadeTransition>(
              find
                  .ancestor(
                    of: find.text(l),
                    matching: find.byType(FadeTransition),
                  )
                  .first,
            )
            .opacity
            .value;
        expect(opacityOf('Mix'), 1);
        for (final l in _labels.where((l) => l != 'Mix')) {
          expect(opacityOf(l), 0, reason: l);
        }
      }
    });
  }

  testWidgets(
    'Floating floats 12 from the sides and 8 + inset above the edge',
    (tester) async {
      await _pump(tester, style: NavBarStyle.floating);
      final r = tester.getRect(find.byType(NavigationBar));
      expect(r.left, 12);
      expect(r.right, 360 - 12);
      expect(r.bottom, 800 - 8 - 24);
      expect(r.height, 64);
    },
  );

  testWidgets('Docked is full width, ends under the inset, has no line', (
    tester,
  ) async {
    for (final mode in <String>['labels', 'classic', 'icons']) {
      await _pump(tester, style: NavBarStyle.docked, labels: mode);
      final r = tester.getRect(find.byType(NavigationBar));
      expect((r.left, r.right), (0.0, 360.0));
      expect(r.bottom, 800, reason: mode);
      // No separation line on the top edge (the old Slim hairline).
      expect(
        find.descendant(
          of: find.byType(ShellNavBar),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).border != null,
          ),
        ),
        findsNothing,
        reason: mode,
      );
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

  for (final style in NavBarStyle.values) {
    for (final mode in <String>['labels', 'classic']) {
      for (final scale in <double>[1.0, 1.3]) {
        testWidgets('${style.name} $mode at 360 dp, text x$scale: no '
            'overflow, labels inside the bar', (tester) async {
          await _pump(tester, style: style, labels: mode, textScale: scale);
          expect(tester.takeException(), isNull);
          final bar = tester.getRect(find.byType(NavigationBar));
          for (final l in mode == 'classic' ? <String>['Mix'] : _labels) {
            // The glyph boxes, not the Text widget: the selected label's box
            // is stretched to its slot.
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.text(l),
                matching: find.byType(RichText),
              ),
            );
            for (final box in paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: l.length),
            )) {
              final r = box.toRect().shift(
                paragraph.localToGlobal(Offset.zero),
              );
              expect(
                bar.contains(r.topLeft) && bar.contains(r.bottomRight),
                isTrue,
                reason: '$l $r in $bar',
              );
            }
          }
        });
      }
    }
  }

  for (final (name, build) in <(String, ThemeData Function(Color))>[
    ('light', buildLightTheme),
    ('dark', buildDarkTheme),
    ('OLED', buildOledTheme),
  ]) {
    // Android splashes with InkSparkle, everything else with InkRipple.
    testWidgets(
      '$name: pressing a destination draws nothing; hover and focus still do',
      variant: const TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.android,
        TargetPlatform.linux,
      }),
      (tester) async {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        addTearDown(
          () => FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.automatic,
        );
        for (final (style, labels) in <(NavBarStyle?, String)>[
          (NavBarStyle.floating, 'labels'),
          (NavBarStyle.floating, 'icons'),
          (NavBarStyle.docked, 'labels'),
          (NavBarStyle.docked, 'classic'),
          (NavBarStyle.docked, 'icons'),
          (null, 'labels'), // tablets
        ]) {
          final reason = '${style?.name ?? 'tablet'} $labels';
          await tester.pumpWidget(const SizedBox());
          await _pump(
            tester,
            style: style,
            labels: labels,
            theme: build(defaultColorSchemeSeedColor),
          );
          final icon = find.byIcon(Icons.home).first;
          final at = tester.getCenter(icon);
          Future<Uint8List> held(TestGesture gesture) async {
            await tester.pump(const Duration(milliseconds: 150));
            await tester.pump(const Duration(milliseconds: 200));
            final shot = await _pixels(tester);
            await gesture.up();
            await tester.pumpAndSettle();
            return shot;
          }

          // The sparkle shader loads on the first press.
          final warmUp = await tester.startGesture(at);
          await tester.pump(const Duration(milliseconds: 150));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await warmUp.up();
          await tester.pumpAndSettle();

          final idle = await _pixels(tester);
          final touched = await held(await tester.startGesture(at));
          expect(listEquals(touched, idle), isTrue, reason: '$reason: touch');

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(at);
          await tester.pumpAndSettle();
          final hovered = await _pixels(tester);
          expect(listEquals(hovered, idle), isFalse, reason: '$reason: hover');
          await mouse.down(at);
          final clicked = await held(mouse);
          expect(
            listEquals(clicked, hovered),
            isTrue,
            reason: '$reason: click while hovered',
          );
          await mouse.removePointer();
          await tester.pumpAndSettle();

          Focus.of(tester.element(icon)).requestFocus();
          await tester.pumpAndSettle();
          final focused = await _pixels(tester);
          expect(listEquals(focused, idle), isFalse, reason: '$reason: focus');
          final pressed = await held(await tester.startGesture(at));
          expect(
            listEquals(pressed, focused),
            isTrue,
            reason: '$reason: touch while focused',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            listEquals(await _pixels(tester), focused),
            isTrue,
            reason: '$reason: Enter',
          );
          await tester.pumpAndSettle();
        }
      },
    );
  }

  testWidgets('RTL mirrors the tab order', (tester) async {
    await _pump(
      tester,
      style: NavBarStyle.floating,
      direction: TextDirection.rtl,
    );
    expect(
      tester.getCenter(find.text('Home')).dx,
      greaterThan(tester.getCenter(find.text('More')).dx),
    );
  });

  testWidgets('Floating corners follow Floating Shape', (tester) async {
    for (final (shape, radius) in <(String, double)>[
      ('square', 8),
      ('rounded', 16),
      ('circle', 32),
    ]) {
      await _pump(tester, style: NavBarStyle.floating, shape: shape);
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
    for (final mode in <String>['icons', 'labels', 'classic']) {
      testWidgets('${style.name} $mode golden', (tester) async {
        await _pump(
          tester,
          style: style,
          labels: mode,
          size: const Size(390, 140),
          bottomInset: 0,
        );
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile('goldens/shell_nav_bar_${style.name}_$mode.png'),
        );
      });
    }
  }
}
