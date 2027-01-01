import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/features/player/presentation/desktop_volume_slider.dart';

import '../../helpers/semantics_update_recorder.dart';

/// Pushes [page] as a route above a plain home screen: the case where
/// material's `Slider` overlay portal sends the engine an orphan semantics node.
Future<void> _pumpPushed(WidgetTester tester, Widget page) async {
  SemanticsUpdateRecorderBinding.clear();
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('home')),
    ),
  );
  navigator.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(body: Center(child: page)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  SemanticsUpdateRecorderBinding();

  group('orphan semantics nodes in a pushed route', () {
    late SemanticsHandle semantics;
    setUp(() => semantics = SemanticsBinding.instance.ensureSemantics());
    tearDown(() => semantics.dispose());

    testWidgets('DesktopVolumeSlider sends none', (tester) async {
      await _pumpPushed(
        tester,
        SizedBox(
          width: 300,
          child: DesktopVolumeSlider(
            volume: 0.4,
            semanticLabel: 'Volume',
            muteTooltip: 'Mute',
            unmuteTooltip: 'Unmute',
            onChanged: (_) {},
            onChangeEnd: (_) {},
            onMuteToggle: () {},
          ),
        ),
      );
      expect(SemanticsUpdateRecorderBinding.orphans, isEmpty);
    });

    for (final enabled in <bool>[true, false]) {
      testWidgets('NavisSlider sends none (enabled: $enabled)', (tester) async {
        await _pumpPushed(
          tester,
          SizedBox(
            width: 300,
            child: NavisSlider(value: 0.3, onChanged: enabled ? (_) {} : null),
          ),
        );
        expect(SemanticsUpdateRecorderBinding.orphans, isEmpty);
      });
    }

    testWidgets('a bare Slider still sends one (guards the premise)', (
      tester,
    ) async {
      await _pumpPushed(
        tester,
        SizedBox(width: 300, child: Slider(value: 0.3, onChanged: (_) {})),
      );
      expect(SemanticsUpdateRecorderBinding.orphans, isNotEmpty);
    });
  });

  group('NavisSlider behaves like Slider', () {
    testWidgets('keeps the Slider size, gestures, key and semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      double? changed;
      double? ended;
      Future<Size> sizeOf(Widget slider) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: <Widget>[SizedBox(width: 300, child: slider)],
              ),
            ),
          ),
        );
        return tester.getSize(find.byType(Slider));
      }

      final bare = await sizeOf(Slider(value: 0.5, onChanged: (_) {}));
      final wrapped = await sizeOf(
        NavisSlider(
          sliderKey: const ValueKey<String>('s'),
          value: 0.5,
          semanticFormatterCallback: (v) => '${(v * 100).round()}%',
          onChanged: (v) => changed = v,
          onChangeEnd: (v) => ended = v,
        ),
      );
      expect(wrapped, bare);
      expect(
        tester.getSize(find.byType(NavisSlider)),
        tester.getSize(find.byType(Slider)),
      );
      // The key lands on the inner Slider so `find.byKey` still sees a Slider.
      expect(
        tester.widget(find.byKey(const ValueKey<String>('s'))),
        isA<Slider>(),
      );
      expect(find.semantics.byValue('50%'), findsOneWidget);
      expect(find.semantics.byAction(SemanticsAction.increase), findsOneWidget);

      await tester.dragFrom(
        tester.getCenter(find.byType(Slider)),
        const Offset(60, 0),
      );
      await tester.pumpAndSettle();
      expect(changed, greaterThan(0.5));
      expect(ended, greaterThan(0.5));
      handle.dispose();
    });

    testWidgets('draws the value indicator in its own unclipped overlay', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: NavisSlider(
                  value: 3,
                  min: 1,
                  max: 12,
                  divisions: 11,
                  label: '3 seconds',
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      // The value indicator is an OverlayPortal child of the slider, so it
      // paints in the slider's own overlay, and that overlay does not clip it.
      final overlay = find.descendant(
        of: find.byType(NavisSlider),
        matching: find.byType(Overlay),
      );
      expect(
        Overlay.of(tester.element(find.byType(Slider))),
        tester.state<OverlayState>(overlay),
      );
      expect(tester.widget<Overlay>(overlay).clipBehavior, Clip.none);
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  // #1880: slider thumbs cast no shadow under Flat panels.
  for (final (name, flat, areas) in <(String, bool, FlatAreas)>[
    ('off', false, const FlatAreas()),
    ('surfaces off', true, const FlatAreas(surfaces: false)),
    ('all', true, const FlatAreas()),
  ]) {
    for (final controls in NavisControlColor.values) {
      for (final own in [false, true]) {
        testWidgets('Flat $name, ${controls.name}, own=$own: thumb shadow', (
          tester,
        ) async {
          final slider = NavisSlider(value: 0.5, onChanged: (_) {});
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDarkTheme(
                Colors.blue,
                flat: flat,
                flatAreas: areas,
                adjustment: ColorAdjustment(controls: controls),
              ),
              home: Scaffold(
                body: own
                    ? Builder(
                        builder: (context) => SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 7,
                            ),
                          ),
                          child: slider,
                        ),
                      )
                    : slider,
              ),
            ),
          );
          final thumb =
              SliderTheme.of(tester.element(find.byType(Slider))).thumbShape
                  as RoundSliderThumbShape?;
          final gone = flat && areas.surfaces;
          expect(thumb?.elevation ?? 1, gone ? 0 : 1);
          expect(thumb?.pressedElevation ?? 6, gone ? 0 : 6);
          if (own) expect(thumb!.enabledThumbRadius, 7);
        });
      }
    }
  }

  // The seek bar swaps its thumb when the waveform arrives: a new Slider then
  // would drop a drag in progress.
  testWidgets('Flat: another thumb shape keeps the Slider state', (
    tester,
  ) async {
    Widget app(SliderComponentShape thumb) => MaterialApp(
      theme: buildDarkTheme(Colors.blue, flat: true),
      home: Scaffold(
        body: SliderTheme(
          data: SliderThemeData(thumbShape: thumb),
          child: NavisSlider(value: 0.5, onChanged: (_) {}),
        ),
      ),
    );
    await tester.pumpWidget(app(const RoundSliderThumbShape()));
    final state = tester.state(find.byType(Slider));
    await tester.pumpWidget(app(SliderComponentShape.noThumb));
    expect(tester.state(find.byType(Slider)), same(state));
  });

  testWidgets('turning Flat on or off keeps the Slider state', (tester) async {
    Widget app({required bool flat}) => MaterialApp(
      theme: buildDarkTheme(Colors.blue, flat: flat),
      home: Scaffold(body: NavisSlider(value: 0.5, onChanged: (_) {})),
    );
    await tester.pumpWidget(app(flat: false));
    final state = tester.state(find.byType(Slider));
    await tester.pumpWidget(app(flat: true));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(Slider)), same(state));
    await tester.pumpWidget(app(flat: false));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(Slider)), same(state));
  });
}
