import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_corner_style.dart';
import 'package:navis/src/theme/navis_theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

void main() {
  for (final style in NavisColorStyle.values) {
    for (final mode in ['light', 'dark', 'oled']) {
      test('$style $mode solid, tonal and white control contracts', () {
        for (final seed in [
          Colors.white,
          Colors.grey,
          Colors.yellow,
          Colors.orange,
          Colors.red,
          Colors.pink,
          Colors.blue,
          Colors.green,
          Colors.brown,
          const Color(0xFFFF1493),
          const Color(0xFF0A1F5C),
        ]) {
          for (final controls in NavisControlColor.values) {
            for (final tint in [0, 3, 5]) {
              final adj = ColorAdjustment(tint: tint, controls: controls);
              final theme = switch (mode) {
                'light' => buildLightTheme(seed, style: style, adjustment: adj),
                'dark' => buildDarkTheme(seed, style: style, adjustment: adj),
                _ => buildOledTheme(seed, style: style, adjustment: adj),
              };
              final scheme = theme.colorScheme;
              final data = theme.extension<NavisColorStyleData>()!;
              expect(data.controls, controls);
              expect(
                _contrast(
                  data.onPlayButtonFill(scheme),
                  data.playButtonFill(scheme),
                ),
                greaterThanOrEqualTo(4.5),
              );
              expect(
                _contrast(
                  data.onTonalControlFill(scheme),
                  data.tonalControlFill(scheme),
                ),
                greaterThanOrEqualTo(4.5),
              );
              if (controls == NavisControlColor.accent) {
                expect(data.playButtonFill(scheme), scheme.primary);
                expect(data.onPlayButtonFill(scheme), scheme.onPrimary);
                expect(
                  data.tonalControlFill(scheme),
                  scheme.secondaryContainer,
                );
                expect(
                  data.onTonalControlFill(scheme),
                  scheme.onSecondaryContainer,
                );
                expect(data.controlEdge, isNull);
                expect(theme.sliderTheme.activeTrackColor, isNull);
              } else {
                expect(data.playButtonFill(scheme), Colors.white);
                expect(data.tonalControlFill(scheme), isNot(Colors.white));
                expect(data.controlEdge == null, mode != 'light');
                if (mode == 'light') {
                  expect(data.controlEdge!.a, closeTo(0.25, 0.01));
                }
                expect(
                  theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
                  Colors.white,
                );
                expect(
                  theme.filledButtonTheme.style!.foregroundColor!.resolve({}),
                  data.onPlayButtonFill(scheme),
                );
                expect(theme.sliderTheme.activeTrackColor, Colors.white);
                expect(theme.sliderTheme.thumbColor, Colors.white);
                expect(
                  theme.sliderTheme.inactiveTrackColor,
                  scheme.surfaceContainerHighest,
                );
                expect(
                  theme.sliderTheme.thumbShape!.getPreferredSize(true, false),
                  const Size(20, 20),
                );
                expect(
                  theme.switchTheme.thumbColor!.resolve({WidgetState.selected}),
                  // White where it reaches 3:1 on the accent.
                  _contrast(Colors.white, scheme.primary) >= 3
                      ? Colors.white
                      : scheme.onPrimary,
                );
                expect(
                  theme.switchTheme.trackColor!.resolve({WidgetState.selected}),
                  scheme.primary,
                );
                expect(
                  theme.navigationBarTheme.indicatorColor,
                  Colors.transparent,
                );
                expect(
                  theme.navigationBarTheme.iconTheme!.resolve({
                    WidgetState.selected,
                  })!.color,
                  scheme.primary,
                );
                expect(
                  theme.navigationBarTheme.iconTheme!.resolve({})!.color,
                  scheme.onSurfaceVariant,
                );
                expect(
                  theme.segmentedButtonTheme.style!.backgroundColor!.resolve({
                    WidgetState.selected,
                  }),
                  data.selectionFill(scheme),
                );
                expect(
                  theme.segmentedButtonTheme.style!.foregroundColor!.resolve({
                    WidgetState.selected,
                  }),
                  data.onSelectionFill(scheme),
                );
                expect(
                  theme.chipTheme.selectedColor,
                  data.selectionFill(scheme),
                );
                expect(
                  WidgetStateProperty.resolveAs<Color?>(
                    theme.chipTheme.labelStyle!.color,
                    {WidgetState.selected},
                  ),
                  data.onSelectionFill(scheme),
                );
                expect(
                  theme.floatingActionButtonTheme.backgroundColor,
                  Colors.white,
                );
                expect(
                  theme.floatingActionButtonTheme.foregroundColor,
                  data.onPlayButtonFill(scheme),
                );
                // One IconButtonTheme serves filled and plain constructors.
                expect(theme.iconButtonTheme.style!.backgroundColor, isNull);
              }
            }
          }
        }
      });
    }
  }

  test('Controls participates in extension equality, copy, snap and cache', () {
    const accent = NavisColorStyleData(
      style: NavisColorStyle.pastel,
      dark: false,
      controls: NavisControlColor.accent,
    );
    final white = accent.copyWith(controls: NavisControlColor.white);
    const whiteAdjustment = ColorAdjustment(controls: NavisControlColor.white);
    expect(
      accent.copyWith(adjustment: whiteAdjustment).controls,
      NavisControlColor.white,
    );

    expect(white, isNot(accent));
    expect(white.hashCode, white.copyWith().hashCode);
    expect(white.copyWith(), white);
    expect(accent.lerp(white, 0.49), same(accent));
    expect(accent.lerp(white, 0.5), same(white));
    final cache = NavisThemeCache();
    ThemeData resolve(ColorAdjustment adj) => cache.resolve(
      seed: Colors.purple,
      brightness: Brightness.light,
      oled: false,
      style: NavisColorStyle.pastel,
      flat: false,
      corners: NavisCornerStyle.rounded,
      adjustment: adj,
    );
    final base = resolve(
      const ColorAdjustment(controls: NavisControlColor.accent),
    );
    final tinted = resolve(const ColorAdjustment(tint: 3));
    final whiteTheme = resolve(
      const ColorAdjustment(controls: NavisControlColor.white),
    );
    expect(tinted, isNot(same(base)));
    expect(whiteTheme, isNot(same(base)));
    expect(whiteTheme.colorScheme, base.colorScheme);
    expect(resolve(const ColorAdjustment(tint: 3)), same(tinted));
    expect(
      resolve(const ColorAdjustment(controls: NavisControlColor.white)),
      same(whiteTheme),
    );
  });

  test('a switched-on toggle shows its knob on every accent', () {
    double c(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    const on = <Set<WidgetState>>[
      {WidgetState.selected},
      {WidgetState.selected, WidgetState.hovered},
      {WidgetState.selected, WidgetState.focused},
      {WidgetState.selected, WidgetState.pressed},
    ];
    final seeds = <Color>[
      for (final preset in presetColors) preset.color,
      Colors.white,
      const Color(0xFFF5F5F5),
      const Color(0xFF9E9E9E),
      Colors.black,
    ];
    final faults = <String>[];
    for (final seed in seeds) {
      for (final style in NavisColorStyle.values) {
        for (final controls in NavisControlColor.values) {
          final adj = ColorAdjustment(controls: controls);
          for (final (mode, theme) in [
            ('light', buildLightTheme(seed, style: style, adjustment: adj)),
            ('dark', buildDarkTheme(seed, style: style, adjustment: adj)),
            ('oled', buildOledTheme(seed, style: style, adjustment: adj)),
          ]) {
            final scheme = theme.colorScheme;
            final toggle = theme.switchTheme;
            final name = '$seed ${style.name} $mode ${controls.name}';
            final white = controls == NavisControlColor.white;
            for (final states in on) {
              final thumb = toggle.thumbColor!.resolve(states)!;
              // Without White Controls the track is Material's: primary.
              final track =
                  toggle.trackColor?.resolve(states) ?? scheme.primary;
              final ratio = c(thumb, track);
              if (ratio < 3) faults.add('$name $states $ratio');
              if (white && c(Colors.white, scheme.primary) >= 3) {
                expect(thumb, Colors.white, reason: name);
              }
            }
            // Off and disabled look as before.
            expect(toggle.thumbColor!.resolve({}), white ? Colors.white : null);
            expect(toggle.trackColor?.resolve({}), isNull);
            expect(
              toggle.thumbColor!.resolve({
                WidgetState.disabled,
                WidgetState.selected,
              }),
              isNull,
            );
          }
        }
      }
    }
    expect(faults, isEmpty, reason: faults.take(12).join('\n'));
  });
}
