import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_output_section.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

/// EQ3-D D1: on desktop and tablets the preset card and the Output card sit
/// side by side once the page is 720 wide (900 while editing inline), text scale
/// <= 1.4; phones and narrow panes keep one column. A 1280 desktop window gives
/// a ~760 wide page.
final _en = AppLocalizationsEn();
Finder get _picker => find.byKey(const ValueKey('eq-preset-picker'));
Finder get _edit => find.byKey(const ValueKey('eq-edit'));
Finder get _presetCard =>
    find.ancestor(of: _picker, matching: find.byType(Card));
Finder get _outputCard => find.ancestor(
  of: find.byType(EqOutputSection),
  matching: find.byType(Card),
);

final _curve = EqConfiguration(
  mode: EqMode.advanced,
  enabled: true,
  filters: const [
    EqFilter(type: EqFilterType.lowShelf, frequencyHz: 100, gainDb: 6, q: .7),
  ],
);

Future<ProviderContainer> _view(
  WidgetTester tester,
  Size size, {
  bool desktop = true,
  double scale = 1,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(const SizedBox());
  final container = await mountView(
    tester,
    size: size,
    desktop: desktop,
    scale: scale,
    theme: theme,
    configuration: _curve,
  );
  await container.read(equalizerProvider.notifier).discardChanges();
  await tester.pumpAndSettle();
  return container;
}

void _expectTwoColumns(WidgetTester tester) {
  final preset = tester.getRect(_presetCard);
  final output = tester.getRect(_outputCard);
  expect(preset.right, lessThan(output.left));
  expect(output.top, preset.top);
}

void _expectOneColumn(WidgetTester tester) {
  final preset = tester.getRect(_presetCard);
  final output = tester.getRect(_outputCard);
  expect(output.top, greaterThanOrEqualTo(preset.bottom));
}

void main() {
  for (final desktop in [true, false]) {
    final who = desktop ? 'desktop' : 'tablet';
    testWidgets('$who: pane 719 is one column, 720 is two', (tester) async {
      await _view(tester, const Size(719, 900), desktop: desktop);
      _expectOneColumn(tester);
      await _view(tester, const Size(720, 900), desktop: desktop);
      _expectTwoColumns(tester);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);
  }

  testWidgets('desktop 952: two cards, Output card sized by the clamp', (
    tester,
  ) async {
    await _view(tester, const Size(952, 900));
    _expectTwoColumns(tester);
    final preset = tester.getRect(_presetCard);
    final output = tester.getRect(_outputCard);
    expect(output.width, closeTo(952 * .4, .5));
    expect(preset.left, 16);
    expect(952 - output.right, 16);
    // "Output" heads the card, inside it.
    expect(
      find.descendant(of: _outputCard, matching: find.text('Output')),
      findsOneWidget,
    );
    // Summary and Edit share a row; the curve is taller than one column's.
    final summary = find.descendant(
      of: _presetCard,
      matching: find.textContaining('Preamp'),
    );
    expect(
      tester.getRect(summary).right,
      lessThanOrEqualTo(tester.getRect(_edit).left),
    );
    expect(
      tester.getCenter(summary).dy,
      closeTo(tester.getCenter(_edit).dy, 20),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('eq-curve'))).height,
      greaterThan(200),
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('desktop 1280 window (pane 760): two columns, about 55/45', (
    tester,
  ) async {
    await _view(tester, const Size(760, 800));
    _expectTwoColumns(tester);
    final preset = tester.getRect(_presetCard);
    final output = tester.getRect(_outputCard);
    final share = preset.width / (preset.width + output.width);
    expect(share, inInclusiveRange(.52, .62));
    expect(output.width, 320);
    expect(tester.getSize(find.byKey(const ValueKey('eq-curve'))).height, 200);
    // The Output rows stay on single lines inside the narrower card.
    expect(tester.getSize(find.text('Reset to Flat')).height, lessThan(24));
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('text 2.0 at 760: one column, no overflow', (tester) async {
    await _view(tester, const Size(760, 800), scale: 2);
    _expectOneColumn(tester);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('editing at pane 760 needs the width: one column, then back', (
    tester,
  ) async {
    await _view(tester, const Size(760, 900));
    _expectTwoColumns(tester);
    await tester.tap(_edit);
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsOneWidget);
    final editorCard = find.ancestor(
      of: find.byType(EqEditorScreen),
      matching: find.byType(Card),
    );
    expect(
      tester.getRect(_outputCard).top,
      greaterThanOrEqualTo(tester.getRect(editorCard).bottom),
    );
    await tester.tap(find.byKey(const ValueKey('eq-inline-done')));
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    _expectTwoColumns(tester);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('desktop 960 window (pane 632): one column, Output below', (
    tester,
  ) async {
    await _view(tester, const Size(632, 700));
    _expectOneColumn(tester);
    final preset = tester.getRect(_presetCard);
    final output = tester.getRect(_outputCard);
    expect(preset.width, lessThanOrEqualTo(720));
    expect(output.width, preset.width);
    expect(preset.center.dx, 316);
    expect(tester.getSize(find.byKey(const ValueKey('eq-curve'))).height, 200);
    expect(
      find.descendant(of: _outputCard, matching: find.text('Output')),
      findsOneWidget,
    );
  }, skip: !sqliteAvailable);

  testWidgets('pane 1590 (1920 window): the row is capped and centred', (
    tester,
  ) async {
    await _view(tester, const Size(1590, 900));
    _expectTwoColumns(tester);
    final preset = tester.getRect(_presetCard);
    final output = tester.getRect(_outputCard);
    expect(output.right - preset.left, lessThanOrEqualTo(1280));
    expect(preset.left, closeTo(1590 - output.right, .5));
    expect(output.width, 400);
  }, skip: !sqliteAvailable);

  testWidgets(
    'tablets: 1280x800 and 800x1280 two columns, 700 one; phones same',
    (tester) async {
      await _view(tester, const Size(1280, 800), desktop: false);
      _expectTwoColumns(tester);
      await _view(tester, const Size(800, 1280), desktop: false);
      _expectTwoColumns(tester);
      await _view(tester, const Size(700, 1280), desktop: false);
      _expectOneColumn(tester);
      // Phone landscape and portrait: no Output card, today's layout.
      for (final size in const [Size(915, 412), Size(390, 844)]) {
        await _view(tester, size, desktop: false);
        expect(_outputCard, findsNothing, reason: '$size');
        expect(find.byType(EqOutputSection), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('eq-curve'))).height,
          200,
        );
        // Full-width Edit under a centred summary, as before.
        expect(
          tester.getSize(_edit).width,
          tester.getSize(_picker).width,
          reason: '$size',
        );
      }
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'text 2.0 at 952: one column, full-width Edit under the summary',
    (tester) async {
      await _view(tester, const Size(952, 900), scale: 2);
      _expectOneColumn(tester);
      final summary = find.descendant(
        of: _presetCard,
        matching: find.textContaining('Preamp'),
      );
      expect(
        tester.getRect(summary).bottom,
        lessThanOrEqualTo(tester.getRect(_edit).top),
      );
      expect(tester.getSize(_edit).width, tester.getSize(_picker).width);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('right-to-left: Output is left of the preset card, zones LTR', (
    tester,
  ) async {
    await mount(
      tester,
      size: const Size(952, 900),
      desktop: true,
      configuration: _curve,
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: EqNoticeFrame(child: EqualizerScreen()),
      ),
    );
    expect(
      tester.getRect(_outputCard).right,
      lessThan(tester.getRect(_presetCard).left),
    );
    expect(
      tester.getCenter(find.text('Bass').first).dx,
      lessThan(tester.getCenter(find.text('Treble').first).dx),
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('desktop popover: field width, no title, labelled, Escape', (
    tester,
  ) async {
    await _view(tester, const Size(952, 900));
    final field = tester.getSize(_picker).width;
    await tester.tap(_picker);
    await tester.pumpAndSettle();
    final popover = find.byKey(const ValueKey('desktopAnchoredPopover'));
    expect(tester.getSize(popover).width, closeTo(field.clamp(360, 560), .5));
    expect(find.text(_en.eqChoosePreset), findsNothing);
    expect(find.text(_en.eqChoosePresetHint), findsNothing);
    expect(
      find.bySemanticsLabel(_en.eqChoosePreset),
      findsWidgets,
      reason: 'the popover is still named for screen readers',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EqPresetLibrary), findsNothing);
    // A tap on a row selects it and closes.
    await tester.tap(_picker);
    await tester.pumpAndSettle();
    final other = EqPreset.builtIns.last;
    final row = find.byKey(ValueKey('eq-preset-${other.id}'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(EqPresetLibrary), findsNothing);
  }, skip: !sqliteAvailable);

  for (final (name, theme, size) in [
    (
      'dark_1280_pane',
      buildDarkTheme(defaultColorSchemeSeedColor),
      const Size(952, 900),
    ),
    (
      'dark_760_pane',
      buildDarkTheme(defaultColorSchemeSeedColor),
      const Size(760, 800),
    ),
    (
      'dark_960_pane',
      buildDarkTheme(defaultColorSchemeSeedColor),
      const Size(632, 700),
    ),
  ]) {
    testWidgets('golden: the view, $name', (tester) async {
      await _view(tester, size, theme: theme);
      await expectLater(
        find.byType(EqualizerScreen),
        matchesGoldenFile('goldens/eq_view_$name.png'),
      );
    }, skip: !sqliteAvailable);
  }

  testWidgets('golden: the popover, dark, 1280 pane', (tester) async {
    await _view(
      tester,
      const Size(952, 900),
      theme: buildDarkTheme(defaultColorSchemeSeedColor),
    );
    await tester.tap(_picker);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/eq_view_popover_dark_1280.png'),
    );
  }, skip: !sqliteAvailable);

  testWidgets(
    'text scale thresholds: Edit stacks above 1.3, columns end above 1.4',
    (tester) async {
      for (final (scale, stacked, two) in const [
        (1.3, false, true),
        (1.31, true, true),
        (1.4, true, true),
        (1.41, true, false),
      ]) {
        await _view(tester, const Size(1280, 900), scale: scale);
        expect(
          tester.getRect(_edit).top >= tester.getRect(_picker).bottom &&
              tester.getSize(_edit).width == tester.getSize(_picker).width,
          stacked,
          reason: 'stacked at $scale',
        );
        expect(
          tester.getRect(_outputCard).left > tester.getRect(_presetCard).right,
          two,
          reason: 'two columns at $scale',
        );
        expect(tester.takeException(), isNull, reason: '$scale');
      }
    },
    skip: !sqliteAvailable,
  );

  testWidgets('a narrow card stacks Edit instead of squeezing the summary', (
    tester,
  ) async {
    await _view(tester, const Size(360, 800));
    expect(tester.getSize(_edit).width, tester.getSize(_picker).width);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);
}
