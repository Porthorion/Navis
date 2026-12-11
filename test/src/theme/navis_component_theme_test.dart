import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_theme.dart';

const _coral = Color(0xFFFFA08C);

ThemeData _theme(String mode, NavisControlColor controls) {
  final adj = ColorAdjustment(controls: controls);
  return switch (mode) {
    'light' => buildLightTheme(_coral, adjustment: adj),
    'dark' => buildDarkTheme(_coral, adjustment: adj),
    _ => buildOledTheme(_coral, adjustment: adj),
  };
}

Future<void> _pump(WidgetTester tester, ThemeData theme, Widget child) =>
    tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  for (final mode in ['light', 'dark', 'oled']) {
    for (final controls in NavisControlColor.values) {
      final name = '$mode ${controls.name}';
      final theme = _theme(mode, controls);
      final scheme = theme.colorScheme;
      final data = theme.extension<NavisColorStyleData>()!;

      test('inputs are filled and borderless at rest, $name', () {
        final input = theme.inputDecorationTheme;
        expect(input.filled, isTrue);
        expect(input.fillColor, scheme.surfaceContainerHighest);
        expect(input.border!.borderSide, BorderSide.none);
        expect(input.enabledBorder, isNull);
        expect(input.focusedBorder!.borderSide.color, scheme.primary);
        expect(input.focusedBorder!.borderSide.width, greaterThan(0));
        expect(input.errorBorder!.borderSide.color, scheme.error);
        expect(input.focusedErrorBorder!.borderSide.color, scheme.error);
      });

      test('segmented buttons are borderless fills, $name', () {
        final style = theme.segmentedButtonTheme.style!;
        expect(style.side!.resolve({}), BorderSide.none);
        expect(
          style.backgroundColor!.resolve({}),
          scheme.surfaceContainerHighest,
        );
        expect(
          style.backgroundColor!.resolve({WidgetState.selected}),
          data.selectionFill(scheme),
        );
        expect(
          style.foregroundColor!.resolve({WidgetState.selected}),
          data.onSelectionFill(scheme),
        );
        expect(style.foregroundColor!.resolve({}), scheme.onSurface);
        final disabled = {WidgetState.disabled};
        expect(
          style.backgroundColor!.resolve(disabled),
          scheme.onSurface.withValues(alpha: 0.12),
        );
        expect(
          style.foregroundColor!.resolve(disabled),
          scheme.onSurface.withValues(alpha: 0.38),
        );
      });

      test(
        'chips are borderless fills with a control-fill selection, $name',
        () {
          final chip = theme.chipTheme;
          final side = chip.side! as WidgetStateProperty<BorderSide?>;
          expect(chip.backgroundColor, scheme.surfaceContainerHighest);
          expect(chip.selectedColor, data.selectionFill(scheme));
          expect(chip.secondarySelectedColor, data.selectionFill(scheme));
          expect(chip.checkmarkColor, data.onSelectionFill(scheme));
          expect(chip.disabledColor, scheme.onSurface.withValues(alpha: 0.12));
          expect(side.resolve({}), BorderSide.none);
          expect(side.resolve({WidgetState.selected}), BorderSide.none);
          expect(
            side.resolve({WidgetState.disabled})!.color,
            scheme.onSurface.withValues(alpha: 0.12),
          );
        },
      );

      test('a selection reads as a fill and its ink is legible, $name', () {
        double c(Color a, Color b) {
          final la = a.computeLuminance(), lb = b.computeLuminance();
          return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
        }

        final seg = theme.segmentedButtonTheme.style!;
        final selected = {WidgetState.selected};
        final segFill = seg.backgroundColor!.resolve(selected)!;
        final unselected = seg.backgroundColor!.resolve({})!;
        expect(c(segFill, unselected), greaterThanOrEqualTo(3));
        expect(c(segFill, scheme.surface), greaterThanOrEqualTo(3));
        expect(
          c(seg.foregroundColor!.resolve(selected)!, segFill),
          greaterThanOrEqualTo(4.5),
        );
        final chip = theme.chipTheme;
        expect(
          c(chip.selectedColor!, chip.backgroundColor!),
          greaterThanOrEqualTo(3),
        );
        expect(c(chip.selectedColor!, scheme.surface), greaterThanOrEqualTo(3));
        expect(
          c(chip.checkmarkColor!, chip.selectedColor!),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('nav bar has no pill and a primary selection, $name', () {
        final nav = theme.navigationBarTheme;
        expect(nav.indicatorColor, Colors.transparent);
        expect(
          nav.iconTheme!.resolve({WidgetState.selected})!.color,
          scheme.primary,
        );
        expect(nav.iconTheme!.resolve({})!.color, scheme.onSurfaceVariant);
        final label = nav.labelTextStyle!.resolve({WidgetState.selected})!;
        expect(label.color, scheme.primary);
        expect(label.fontWeight, FontWeight.w600);
        expect(nav.labelTextStyle!.resolve({})!.color, scheme.onSurfaceVariant);
      });
    }
  }

  group('input rendering', () {
    final theme = _theme('oled', NavisControlColor.accent);

    // The side drawn for the decorator's current border, read from the paint
    // path's decoration: enabled has none, focused and error have one.
    InputBorder borderOf(WidgetTester tester) {
      final decorator = tester.widget<InputDecorator>(
        find.byType(InputDecorator).first,
      );
      final themed = theme.inputDecorationTheme;
      final focused = decorator.isFocused;
      final error = decorator.decoration.errorText != null;
      return error
          ? (focused ? themed.focusedErrorBorder! : themed.errorBorder!)
          : (focused ? themed.focusedBorder! : themed.border!);
    }

    testWidgets('a labelled TextField is borderless, focus ring on focus', (
      tester,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await _pump(
        tester,
        theme,
        TextField(
          focusNode: node,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
      );
      expect(borderOf(tester).borderSide, BorderSide.none);
      node.requestFocus();
      await tester.pump();
      expect(borderOf(tester).borderSide.color, theme.colorScheme.primary);
    });

    testWidgets('error keeps a visible side', (tester) async {
      await _pump(
        tester,
        theme,
        const TextField(
          decoration: InputDecoration(labelText: 'Name', errorText: 'Bad'),
        ),
      );
      expect(borderOf(tester).borderSide.color, theme.colorScheme.error);
    });

    testWidgets('a DropdownButtonFormField builds with the filled theme', (
      tester,
    ) async {
      await _pump(
        tester,
        theme,
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<int>(
            initialValue: 1,
            decoration: const InputDecoration(labelText: 'Pick'),
            items: const [DropdownMenuItem(value: 1, child: Text('One'))],
            onChanged: (_) {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('One'), findsOneWidget);
    });
  });
}
