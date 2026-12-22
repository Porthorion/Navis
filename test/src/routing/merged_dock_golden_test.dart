// Goldens of the merged floating nav + mini player object (#1325 part 2):
// three Player Separations x three Floating Shapes (and the Compact player
// x three Separations, #1389), and the nav bar alone
// with nothing playing, at 360 and 412 dp, dark. Icons Only (Floating Nav
// Labels): the bar alone (stored Docked mini player, nothing playing) and
// the merged object.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/dock_shell_harness.dart';

void main() {
  for (final width in <double>[360, 412]) {
    final size = Size(width, 800);
    const homeBar = EdgeInsets.only(bottom: 34);
    for (final separation in <String>['none', 'divider', 'plate']) {
      for (final shape in <String>['rounded', 'square', 'circle']) {
        testDockApp('${width.toInt()} $separation $shape', (tester) async {
          await pumpDockShell(
            tester,
            size,
            padding: homeBar,
            separation: separation,
            shape: shape,
          );
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile(
              'goldens/merged_dock_${separation}_${shape}_${width.toInt()}.png',
            ),
          );
        });
      }
    }
    for (final separation in <String>['none', 'divider', 'plate']) {
      testDockApp('${width.toInt()} Compact $separation', (tester) async {
        await pumpDockShell(
          tester,
          size,
          padding: homeBar,
          separation: separation,
          style: 'compact',
        );
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile(
            'goldens/merged_dock_compact_${separation}_${width.toInt()}.png',
          ),
        );
      });
    }
    testDockApp('${width.toInt()} Icons Only: nothing playing, stored Docked', (
      tester,
    ) async {
      await pumpDockShell(
        tester,
        size,
        padding: homeBar,
        style: 'docked',
        playback: null,
        navLabels: 'icons',
      );
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile(
          'goldens/merged_dock_icons_alone_${width.toInt()}.png',
        ),
      );
    });
    testDockApp('${width.toInt()} Icons Only: merged, None, rounded', (
      tester,
    ) async {
      await pumpDockShell(tester, size, padding: homeBar, navLabels: 'icons');
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile(
          'goldens/merged_dock_icons_merged_${width.toInt()}.png',
        ),
      );
    });
    // #1393: the Docked strip under the Docked bar (Icon Only too). Under the
    // Floating bar a stored Docked is drawn as the merged Floating object.
    for (final nav in <String>['floating', 'docked', 'dockedIcons']) {
      testDockApp('${width.toInt()} Docked + $nav', (tester) async {
        await pumpDockShell(
          tester,
          size,
          padding: homeBar,
          style: 'docked',
          navStyle: nav == 'floating' ? 'floating' : 'docked',
          navLabels: nav == 'dockedIcons' ? 'icons' : 'labels',
        );
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/docked_${nav}_${width.toInt()}.png'),
        );
      });
    }
    testDockApp('${width.toInt()} nothing playing: the nav bar alone', (
      tester,
    ) async {
      await pumpDockShell(tester, size, padding: homeBar, playback: null);
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/merged_dock_idle_${width.toInt()}.png'),
      );
    });
  }
}
