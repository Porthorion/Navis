import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

final _en = AppLocalizationsEn();
EqState _state(ProviderContainer c) => c.read(equalizerProvider).requireValue;
Finder get _picker => find.byKey(const ValueKey('eq-preset-picker'));
Finder get _edit => find.byKey(const ValueKey('eq-edit'));

/// Plain text of a zone chip ("+2.2 dB").
String _chip(WidgetTester tester, String zone) => tester
    .widgetList<RichText>(
      find.descendant(
        of: find.byKey(ValueKey('eq-chip-$zone')),
        matching: find.byType(RichText),
      ),
    )
    .map((w) => w.text.toPlainText())
    .join(' ')
    .replaceFirst(RegExp(r'^[A-Za-z]+ '), '');

/// A saved-curve view: no draft, optionally the engine report.
Future<ProviderContainer> _view(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool desktop = false,
  double scale = 1,
  EqConfiguration? configuration,
  ThemeData? theme,
  bool discard = true,
}) async {
  final container = await mountView(
    tester,
    size: size,
    desktop: desktop,
    scale: scale,
    theme: theme,
    configuration:
        configuration ?? EqConfiguration.flat().copyWith(enabled: true),
  );
  if (discard) {
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
  }
  return container;
}

Future<void> _report(
  WidgetTester tester,
  ProviderContainer container, {
  required bool applied,
  String? reason,
}) async {
  final value = _state(container);
  final config = value.configuration;
  container.read(equalizerProvider.notifier).state = AsyncData(
    value.copyWith(
      application: EqApplicationState(
        desired: config,
        applied: config.copyWith(enabled: applied),
        sampleRate: 48000,
        responseSampleRate: 48000,
        reason: reason,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _bassBoost = EqConfiguration(
  mode: EqMode.advanced,
  enabled: true,
  filters: const [
    EqFilter(type: EqFilterType.lowShelf, frequencyHz: 100, gainDb: 6, q: .7),
  ],
);

void main() {
  testWidgets('the view is one card: selector, status, curve, chips, Edit', (
    tester,
  ) async {
    final container = await _view(tester);
    // A user preset (the default Flat is built-in and reads "Edit a Copy").
    await container.read(equalizerProvider.notifier).saveAs('Mine');
    await _report(tester, container, applied: true);
    expect(_picker, findsOneWidget);
    expect(find.text('On · Applied'), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-curve')), findsOneWidget);
    // Zone labels under the curve and the chips.
    for (final zone in ['Bass', 'Mids', 'Treble']) {
      expect(find.text(zone), findsNWidgets(2));
    }
    expect(find.text('Edit Preset'), findsOneWidget);
    expect(find.byType(EqPresetLibrary), findsNothing);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).bottomNavigationBar,
      isNull,
    );
    expect(find.byKey(const ValueKey('eq-enable')), findsOneWidget);
    // Switch only: no On/Off word beside it.
    expect(find.text('Off'), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('a 960 window pane: a single centred column no wider than 720', (
    tester,
  ) async {
    await _view(tester, size: const Size(632, 800), desktop: true);
    final rect = tester.getRect(_picker);
    expect(rect.width, lessThanOrEqualTo(720));
    expect(rect.center.dx, 316);
    expect(find.byType(Scrollable), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('chips show the mean zone gain; a flat curve is 0.0, not -0.0', (
    tester,
  ) async {
    final container = await _view(tester);
    for (final zone in ['bass', 'mids', 'treble']) {
      expect(_chip(tester, zone), '0.0 dB');
    }
    await container
        .read(equalizerProvider.notifier)
        .setConfiguration(_bassBoost);
    await tester.pumpAndSettle();
    final bass = double.parse(_chip(tester, 'bass').replaceAll(' dB', ''));
    expect(bass, greaterThan(3));
    expect(_chip(tester, 'treble'), isNot(contains('+')));
  }, skip: !sqliteAvailable);

  testWidgets('Off: the switch gives the Off status and dims the chips', (
    tester,
  ) async {
    final container = await _view(tester);
    await tester.tap(find.byKey(const ValueKey('eq-enable')));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.enabled, isFalse);
    expect(
      find.text('Off · The equalizer is not being applied'),
      findsOneWidget,
    );
    final chips = find.ancestor(
      of: find.byKey(const ValueKey('eq-chip-bass')),
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(chips.first).opacity, .5);
  }, skip: !sqliteAvailable);

  testWidgets(
    'enabled but not applied reads "On · Not applied" with its reason, never Off',
    (tester) async {
      final container = await _view(tester);
      const reason = 'Casting to a receiver without an equalizer.';
      await _report(tester, container, applied: false, reason: reason);
      expect(find.text('On · Not applied'), findsOneWidget);
      expect(find.text(reason), findsWidgets);
      expect(find.textContaining('Off ·'), findsNothing);
      // The quick surfaces read the same shared label (no reason of their own).
      expect(eqQuickSummary(_state(container), _en), endsWith('Not applied'));
    },
    skip: !sqliteAvailable,
  );

  testWidgets('a built-in preset: tag, note, Edit a Copy, editor eyebrow', (
    tester,
  ) async {
    final container = await _view(tester);
    final preset = EqPreset.builtIns.last;
    await container.read(equalizerProvider.notifier).selectPreset(preset);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _picker, matching: find.text('Built In')),
      findsOneWidget,
    );
    expect(find.text(_en.eqBuiltInNote), findsOneWidget);
    expect(find.text('Edit a Copy'), findsOneWidget);
    await tester.tap(_edit);
    await tester.pumpAndSettle();
    expect(find.text('Editing a copy of ${preset.name}'), findsOneWidget);
    final base = _state(container).configuration;
    await container
        .read(equalizerProvider.notifier)
        .setConfiguration(base.copyWith(preampDb: -2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('eq-save')), findsOneWidget);
    expect(
      find.text('Save as New').evaluate().isNotEmpty ||
          find.byTooltip('Save as New').evaluate().isNotEmpty,
      isTrue,
    );
  }, skip: !sqliteAvailable);

  testWidgets('a user preset edits as "Editing preset"', (tester) async {
    final container = await _view(tester);
    await container.read(equalizerProvider.notifier).saveAs('Mine');
    await tester.pumpAndSettle();
    expect(find.text('Edit Preset'), findsOneWidget);
    await tester.tap(_edit);
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsOneWidget);
    expect(find.text('Editing preset'), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('a draft shows Resume Editing and Unsaved Changes', (
    tester,
  ) async {
    final container = await _view(tester);
    await container
        .read(equalizerProvider.notifier)
        .setConfiguration(
          _state(container).configuration.copyWith(preampDb: -2),
        );
    await tester.pumpAndSettle();
    expect(find.text('Resume Editing'), findsOneWidget);
    expect(find.textContaining('Unsaved Changes'), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets(
    'Choose a Preset lists actions and presets; a tap applies + closes',
    (tester) async {
      final container = await _view(tester);
      await _openSheet(tester);
      expect(find.text('Choose a Preset'), findsOneWidget);
      for (final label in ['Find in AutoEQ', 'Import', 'Save as New']) {
        expect(find.text(label), findsOneWidget);
      }
      // No user presets yet: that section is hidden, Built In stays.
      expect(find.text(_en.eqYourPresets), findsNothing);
      expect(find.text(_en.eqBuiltInPresets), findsWidgets);
      final preset = EqPreset.builtIns.last;
      final row = find.byKey(ValueKey('eq-preset-${preset.id}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(_state(container).selectedPresetId, preset.id);
      expect(find.byType(EqPresetLibrary), findsNothing);
      expect(find.byType(EqualizerScreen), findsOneWidget);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('Your Presets shows once one exists; row menu order', (
    tester,
  ) async {
    final container = await _view(tester);
    final mine = (await container
        .read(equalizerProvider.notifier)
        .saveAs('Mine'))!;
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _openSheet(tester);
    expect(find.text(_en.eqYourPresets), findsOneWidget);
    Future<List<String>> menu(EqPreset preset) async {
      final button = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is EqPresetMenu && w.preset.id == preset.id,
        ),
        matching: find.byType(PopupMenuButton<String>),
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      final items = tester.widgetList<PopupMenuItem<String>>(
        find.byType(PopupMenuItem<String>),
      );
      final order = items.map((i) => i.value!).toList();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      return order;
    }

    expect(await menu(mine), ['rename', 'duplicate', 'export', 'delete']);
    expect(await menu(EqPreset.builtIns.first), ['duplicate', 'export']);
    expect(find.byTooltip('More options for Mine'), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets(
    'desktop: Choose a Preset is an anchored popover; Escape closes',
    (tester) async {
      await _view(tester, size: const Size(1280, 800), desktop: true);
      await _openSheet(tester);
      expect(find.byType(EqPresetLibrary), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(EqPresetLibrary), findsNothing);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('text 2.0 at 320x720 lays out without overflow, sheet too', (
    tester,
  ) async {
    await _view(tester, size: const Size(320, 720), scale: 2);
    expect(tester.takeException(), isNull);
    await _openSheet(tester);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('two quick taps on a preset row close the sheet, not the page', (
    tester,
  ) async {
    await _view(tester);
    await _openSheet(tester);
    final preset = EqPreset.builtIns.last;
    final row = find.byKey(ValueKey('eq-preset-${preset.id}'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final tap = tester.widget<InkWell>(
      find.descendant(of: row, matching: find.byType(InkWell)).first,
    );
    tap.onTap!();
    tap.onTap!();
    await tester.pumpAndSettle();
    expect(find.byType(EqPresetLibrary), findsNothing);
    expect(find.byType(EqualizerScreen), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('semantics: switch toggled, chips and selector are labelled', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final container = await _view(tester);
    final name = _state(container).displayName('Custom');
    final toggle = tester.getSemantics(
      find.bySemanticsLabel('Enable Equalizer'),
    );
    expect(
      toggle.getSemanticsData().flagsCollection.isToggled,
      Tristate.isTrue,
    );
    expect(toggle.rect.height, greaterThanOrEqualTo(48));
    expect(find.bySemanticsLabel('Preset, $name'), findsOneWidget);
    expect(find.bySemanticsLabel('Bass'), findsWidgets);
    handle.dispose();
  }, skip: !sqliteAvailable);

  for (final (name, builder) in <(String, Future<void> Function(WidgetTester))>[
    (
      'builtin',
      (tester) async {
        final container = await _view(
          tester,
          theme: buildDarkTheme(defaultColorSchemeSeedColor),
        );
        await container
            .read(equalizerProvider.notifier)
            .selectPreset(EqPreset.builtIns.last);
        await tester.pumpAndSettle();
      },
    ),
    (
      'off',
      (tester) async {
        final container = await _view(
          tester,
          theme: buildDarkTheme(defaultColorSchemeSeedColor),
          configuration: _bassBoost,
        );
        await container
            .read(equalizerProvider.notifier)
            .setEnabled(enabled: false);
        await tester.pumpAndSettle();
      },
    ),
    (
      'sheet',
      (tester) async {
        await _view(
          tester,
          theme: buildDarkTheme(defaultColorSchemeSeedColor),
          configuration: _bassBoost,
        );
        await _openSheet(tester);
      },
    ),
  ]) {
    testWidgets('golden: the view, $name, dark, 390', (tester) async {
      await builder(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/eq_view_${name}_dark_390.png'),
      );
    }, skip: !sqliteAvailable);
  }
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(_picker);
  await tester.pumpAndSettle();
}
