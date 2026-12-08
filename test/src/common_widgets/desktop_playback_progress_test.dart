import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';

import '../../helpers/test_theme.dart';

void main() {
  for (final width in [400.0, 220.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('hour labels remain visible at $width / $scale', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: testTheme(),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: width,
                    child: DesktopPlaybackProgress(
                      elapsed: '1:02:03',
                      total: '10:02:03',
                      liveLabel: 'LIVE',
                      seekBar: Slider(value: 0.5, onChanged: (_) {}),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('1:02:03'), findsOneWidget);
        expect(find.text('10:02:03'), findsOneWidget);
        expect(
          find.byKey(
            ValueKey(
              width == 220 || scale == 2
                  ? 'desktopProgressStacked'
                  : 'desktopProgressInline',
            ),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  Future<double> playerHeightAt(
    WidgetTester tester,
    Size size,
    double scale,
  ) async {
    late double height;
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(scale),
          ),
          child: Builder(
            builder: (context) {
              height = DesktopPlaybackProgress.playerHeight(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return height;
  }

  for (final size in const [
    Size(800, 600),
    Size(1008, 800),
    Size(1440, 1000),
  ]) {
    testWidgets('player bar is 72 high at scale 1 in a $size window', (
      tester,
    ) async {
      expect(await playerHeightAt(tester, size, 1), 72);
    });
  }

  testWidgets('player bar grows with text scale past 72', (tester) async {
    const size = Size(1280, 800);
    // 1.3: the title, artist and source lines (26.0 + 2 * 20.7 + 10) set it.
    expect(await playerHeightAt(tester, size, 1.3), closeTo(77.522, 0.01));
    // 2.0: one stacked label row (40 + 4 + 32 + 32 + 8) sets it.
    expect(await playerHeightAt(tester, size, 2), closeTo(116, 0.01));
  });

  // The test font makes '00:00:00' 92 px wide: it needs 320 beside the seek
  // bar, the centre cluster is 284 at 700 px and 384 at 800 px.
  testWidgets('player bar reserves a stacked label row only below 320 px', (
    tester,
  ) async {
    expect(await playerHeightAt(tester, const Size(700, 600), 1), 88);
    expect(await playerHeightAt(tester, const Size(800, 600), 1), 72);
  });

  testWidgets('the seek row is 20 high', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: DesktopPlaybackProgress(
                elapsed: '00:00:00',
                total: '00:00:00',
                liveLabel: 'LIVE',
                seekBar: Slider(value: 0.5, onChanged: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('desktopProgressInline')), findsOneWidget);
    expect(tester.getSize(find.byType(Slider)).height, 20);
  });

  testWidgets('progress stacks under the seek bar at width 280, scale 2', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                child: DesktopPlaybackProgress(
                  elapsed: '00:00:00',
                  total: '00:00:00',
                  liveLabel: 'LIVE',
                  seekBar: Slider(value: 0.5, onChanged: (_) {}),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('desktopProgressStacked')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown durations and live radio have distinct presentations', (
    tester,
  ) async {
    Future<void> pump({required bool live}) => tester.pumpWidget(
      MaterialApp(
        theme: testTheme(),
        home: Scaffold(
          body: DesktopPlaybackProgress(
            elapsed: '--:--',
            total: '--:--',
            liveLabel: 'LIVE',
            isLive: live,
            seekBar: const SizedBox(),
          ),
        ),
      ),
    );
    await pump(live: false);
    expect(find.text('--:--'), findsNWidgets(2));
    await pump(live: true);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('--:--'), findsNothing);
    expect(find.byKey(const ValueKey('desktopProgressInline')), findsNothing);
  });
}
