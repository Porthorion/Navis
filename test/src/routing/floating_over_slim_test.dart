// #1404: the Floating mini player over the Slim Bar and Icon Only nav styles
// hovers over the page: the gap between the card and the bar shows the page
// (under the halo), not a page-colour strip.
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';

import '../../helpers/dock_shell_harness.dart';

const _red = Color(0xFFFF0000);

void main() {
  const phone = Size(390, 800);
  const homeBar = EdgeInsets.only(bottom: 34);

  for (final nav in <String>['slim', 'iconOnly']) {
    for (final theme in <String>['dark', 'light']) {
      testDockApp('Floating over $nav ($theme): the gap shows the page', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          phone,
          padding: homeBar,
          navStyle: nav,
          themeMode: theme,
        );
        // A page of solid red running behind the card and the bar.
        Navigator.of(tester.element(find.byType(HomeScreen).first)).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                const Scaffold(backgroundColor: _red, body: SizedBox.expand()),
          ),
        );
        await settleDock(tester, 8);
        final card = tester.getRect(find.byType(MiniDockCard).first);
        // 7 dp under the card: inside the 8 dp gap, next to the bar.
        final px = await tester.runAsync(() async {
          final image = await captureImage(
            tester.element(
              find.byKey(const ValueKey<String>('appShellScaffold')),
            ),
          );
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          // The capture's scale is its own: derive it from the width.
          final scale = image.width / phone.width;
          final x = (195 * scale).round();
          final y = ((card.bottom + 7) * scale).round();
          final i = (y * image.width + x) * 4;
          return (data.getUint8(i), data.getUint8(i + 1));
        });
        final (r, g) = px!;
        // A page-colour strip is grey (r == g); the red page shows through.
        expect(r - g, greaterThan(40), reason: 'the gap paints the page');
      });
    }
  }

  // Rows scrolling under the card and the gap, for the eye.
  for (final nav in <String>['slim', 'iconOnly']) {
    for (final theme in <String>['dark', 'light']) {
      testDockApp('golden: Floating over $nav ($theme)', (tester) async {
        await pumpDockShell(
          tester,
          phone,
          padding: homeBar,
          navStyle: nav,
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
