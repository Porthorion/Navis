// Android 3-button navigation: a page-colour band behind the system buttons
// under the Floating Capsule (#1406). Gesture navigation keeps no band.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';

import '../../helpers/dock_shell_harness.dart';

const _phone = Size(390, 844);
const _bandKey = ValueKey<String>('threeButtonBand');

Color _pageColor(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(HomeScreen).first))
        .scaffoldBackgroundColor;

void main() {
  group('threeButtonBandHeight', () {
    test('Android with a tall bottom inset and no gesture area', () {
      expect(
        threeButtonBandHeight(
          platform: TargetPlatform.android,
          viewPaddingBottom: 48,
          gestureInsetBottom: 0,
        ),
        48,
      );
    });

    for (final (label, platform, view, gesture)
        in <(String, TargetPlatform, double, double)>[
          (
            'gesture navigation (handle inset, gesture area)',
            TargetPlatform.android,
            24,
            32,
          ),
          (
            'gesture navigation reporting no gesture area',
            TargetPlatform.android,
            24,
            0,
          ),
          ('no inset', TargetPlatform.android, 0, 0),
          ('iOS home bar', TargetPlatform.iOS, 48, 0),
          ('desktop', TargetPlatform.linux, 48, 0),
        ]) {
      test('none for $label', () {
        expect(
          threeButtonBandHeight(
            platform: platform,
            viewPaddingBottom: view,
            gestureInsetBottom: gesture,
          ),
          0,
        );
      });
    }
  });

  for (final dark in [true, false]) {
    final mode = dark ? 'dark' : 'light';
    for (final playing in [false, true]) {
      testDockApp(
        '3-button ($mode, ${playing ? 'player' : 'idle'}): page-colour band '
        'at the bottom, capsule above it',
        (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          await pumpDockShell(
            tester,
            _phone,
            padding: const EdgeInsets.only(bottom: 48),
            playback: playing ? dockPlaying : null,
          );
          final band = find.byKey(_bandKey);
          expect(band, findsOneWidget);
          final rect = tester.getRect(band);
          expect(rect.bottom, _phone.height);
          expect(rect.height, 48);
          expect(rect.width, _phone.width);
          final fill = tester.widget<ColoredBox>(
            find.descendant(of: band, matching: find.byType(ColoredBox)),
          );
          expect(fill.color, _pageColor(tester));
          // The capsule floats above the band, not into it.
          expect(
            tester.getRect(find.byType(NavigationBar)).bottom,
            lessThanOrEqualTo(rect.top),
          );
        },
      );
    }
  }

  testDockApp('3-button: the page still runs behind the capsule', (
    tester,
  ) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 48),
    );
    expect(tester.getRect(find.byType(HomeScreen).first).bottom, _phone.height);
  });

  testDockApp('gesture navigation: no band', (tester) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 24),
      gestureBottom: 32,
    );
    expect(find.byKey(_bandKey), findsNothing);
  });

  for (final style in ['slim', 'iconOnly']) {
    testDockApp('3-button, $style bar paints its own inset: no band', (
      tester,
    ) async {
      await pumpDockShell(
        tester,
        _phone,
        padding: const EdgeInsets.only(bottom: 48),
        navStyle: style,
      );
      expect(find.byKey(_bandKey), findsNothing);
    });
  }

  testDockApp('3-button: the band leaves with the keyboard', (tester) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 48),
    );
    expect(find.byKey(_bandKey), findsOneWidget);
    setDockInsets(tester, const EdgeInsets.only(bottom: 48), 300);
    await tester.pump();
    await settleDock(tester, 8);
    expect(
      find.descendant(
        of: find.byKey(_bandKey),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
  });
}
