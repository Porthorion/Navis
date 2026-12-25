// #1404: the Floating mini player over the Docked nav bar (Labels and Icon Only)
// hovers over the page: the gap between the card and the bar shows the page
// (under the halo), not a page-colour strip.
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';

import '../../helpers/dock_shell_harness.dart';

const _red = Color(0xFFFF0000);

/// Pushes a solid red page and returns the (red, green) channels of the pixel
/// [below] dp under the mini card, on the card's centre line.
Future<(int, int)> _gapPixel(
  WidgetTester tester,
  Size view,
  double below,
) async {
  Navigator.of(tester.element(find.byType(HomeScreen).first)).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          const Scaffold(backgroundColor: _red, body: SizedBox.expand()),
    ),
  );
  await settleDock(tester, 8);
  final card = tester.getRect(find.byType(MiniDockCard).first);
  final px = await tester.runAsync(() async {
    final image = await captureImage(
      tester.element(find.byKey(const ValueKey<String>('appShellScaffold'))),
    );
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    // The capture's scale is its own: derive it from the width.
    final scale = image.width / view.width;
    final x = (card.center.dx * scale).round();
    final y = ((card.bottom + below) * scale).round();
    final i = (y * image.width + x) * 4;
    return (data.getUint8(i), data.getUint8(i + 1));
  });
  return px!;
}

void main() {
  const phone = Size(390, 800);
  const homeBar = EdgeInsets.only(bottom: 34);

  for (final nav in <String>['docked', 'dockedIcons']) {
    for (final theme in <String>['dark', 'light']) {
      testDockApp('Floating over $nav ($theme): the gap shows the page', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          phone,
          padding: homeBar,
          navStyle: 'docked',
          navLabels: nav == 'dockedIcons' ? 'icons' : 'labels',
          themeMode: theme,
        );
        // 7 dp under the card: inside the 8 dp gap, next to the bar.
        final (r, g) = await _gapPixel(tester, phone, 7);
        // A page-colour strip is grey (r == g); the red page shows through.
        expect(r - g, greaterThan(40), reason: 'the gap paints the page');
      });
    }
  }

  // The page ends above these bars (it does not run behind them), so the gap
  // keeps its page-colour strip: rows must not show clipped under the halo.
  testDockApp('tablet portrait bottom bar: the gap stays page colour', (
    tester,
  ) async {
    const tablet = Size(834, 1112);
    await pumpDockShell(tester, tablet);
    // 14 dp under the 72 dp card: inside the 16 dp gap, past most of the halo.
    final (r, g) = await _gapPixel(tester, tablet, 14);
    expect(r - g, lessThan(10), reason: 'the strip hides the page');
  });

  testDockApp('tablet landscape rail: the gap stays page colour', (
    tester,
  ) async {
    const rail = Size(1194, 834);
    await pumpDockShell(tester, rail);
    final (r, g) = await _gapPixel(tester, rail, 6);
    expect(r - g, lessThan(10), reason: 'the strip hides the page');
  });

  // Rows scrolling under the card and the gap, for the eye.
  for (final nav in <String>['docked', 'dockedIcons']) {
    for (final theme in <String>['dark', 'light']) {
      testDockApp('golden: Floating over $nav ($theme)', (tester) async {
        await pumpDockShell(
          tester,
          phone,
          padding: homeBar,
          navStyle: 'docked',
          navLabels: nav == 'dockedIcons' ? 'icons' : 'labels',
          themeMode: theme,
        );
        Navigator.of(tester.element(find.byType(HomeScreen).first)).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: ListView(
                padding: EdgeInsets.zero,
                children: <Widget>[
                  for (var i = 0; i < 30; i++)
                    SizedBox(
                      height: 48,
                      child: ColoredBox(
                        color: i.isEven
                            ? const Color(0xFFE53935)
                            : const Color(0xFF1E88E5),
                        child: Center(child: Text('row $i')),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        await settleDock(tester, 8);
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/floating_over_${nav}_$theme.png'),
        );
      });
    }
  }
}
