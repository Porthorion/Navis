import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/presentation/desktop_volume_slider.dart';

void main() {
  testWidgets('exposes named volume and mute controls to accessibility', (
    tester,
  ) async {
    var muted = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DesktopVolumeSlider(
            volume: 0.37,
            semanticLabel: 'Playback volume',
            muteTooltip: 'Mute Playback',
            unmuteTooltip: 'Unmute Playback',
            onChanged: (_) {},
            onChangeEnd: (_) {},
            onMuteToggle: () => muted = true,
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Playback volume'), findsOneWidget);
    expect(find.byTooltip('Mute Playback'), findsOneWidget);
    await tester.tap(find.byTooltip('Mute Playback'));
    expect(muted, isTrue);
  });

  testWidgets('reports the final value when slider interaction completes', (
    tester,
  ) async {
    double? completedValue;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DesktopVolumeSlider(
            volume: 0.5,
            semanticLabel: 'Playback volume',
            muteTooltip: 'Mute Playback',
            unmuteTooltip: 'Unmute Playback',
            onChanged: (_) {},
            onChangeEnd: (value) => completedValue = value,
            onMuteToggle: () {},
          ),
        ),
      ),
    );

    final slider = find.byType(Slider);
    final center = tester.getCenter(slider);
    await tester.dragFrom(center, const Offset(40, 0));
    await tester.pumpAndSettle();

    expect(completedValue, isNotNull);
    expect(completedValue, greaterThan(0.5));
  });

  testWidgets('disabled: no percentage is claimed', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DesktopVolumeSlider(
              volume: 1,
              enabled: false,
              disabledTooltip: 'Volume is set on TV',
              semanticLabel: 'Playback volume',
              muteTooltip: 'Mute Playback',
              unmuteTooltip: 'Unmute Playback',
              onChanged: (_) {},
              onChangeEnd: (_) {},
              onMuteToggle: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.semantics.byValue(RegExp('%')), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(Slider)));
    await tester.pump();
    expect(find.textContaining('%'), findsNothing);
    semantics.dispose();
  });

  testWidgets('expanded mode fills the width offered by its player pane', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 312,
              child: DesktopVolumeSlider(
                key: const ValueKey<String>('expanded-volume'),
                volume: 0.5,
                expanded: true,
                semanticLabel: 'Playback volume',
                muteTooltip: 'Mute Playback',
                unmuteTooltip: 'Unmute Playback',
                onChanged: (_) {},
                onChangeEnd: (_) {},
                onMuteToggle: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('expanded-volume')))
          .width,
      312,
    );
  });
}
