import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';
import 'package:navis/src/features/equalizer/presentation/eq_output_section.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

EqState _state(ProviderContainer c) => c.read(equalizerProvider).requireValue;

Finder get _edit => find.byKey(const ValueKey('eq-edit'));

Finder _menuOf(EqPreset preset) => find.descendant(
  of: find.byWidgetPredicate(
    (w) => w is EqPresetMenu && w.preset.id == preset.id,
  ),
  matching: find.byType(PopupMenuButton<String>),
);

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('eq-preset-picker')));
  await tester.pumpAndSettle();
}

/// Removes the Choose a Preset route from under whatever is open on top of it
/// (a dialog), so the library unmounts.
Future<void> _removeSheet(WidgetTester tester) async {
  final context = tester.element(find.byType(EqPresetLibrary));
  Navigator.of(context).removeRoute(ModalRoute.of(context)!);
  await tester.pump();
}

Future<void> _tapMenu(WidgetTester tester, EqPreset preset, String item) async {
  if (find.byType(EqPresetLibrary).evaluate().isEmpty) await _openSheet(tester);
  final menu = _menuOf(preset);
  await tester.ensureVisible(menu);
  await tester.pumpAndSettle();
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

EqGraphPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((p) => p.painter)
    .whereType<EqGraphPainter>()
    .single;

/// Saves [_goldenCurve] as "Mine" and edits it: one more filter, or just a
/// gain change when [addFilter] is false.
Future<ProviderContainer> _mountDraft(
  WidgetTester tester, {
  bool addFilter = true,
  double scale = 1,
  ThemeData? theme,
}) async {
  final container = await mountView(
    tester,
    configuration: _goldenCurve,
    scale: scale,
    theme: theme,
  );
  final controller = container.read(equalizerProvider.notifier);
  await controller.saveAs('Mine');
  final saved = _state(container).configuration;
  await controller.setConfiguration(
    addFilter
        ? saved.copyWith(
            filters: [
              ...saved.filters,
              const EqFilter(frequencyHz: 1000, gainDb: 4, q: 1),
            ],
          )
        : saved.copyWith(preampDb: -6),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('deleting a preset toasts with Undo, and Undo restores it', (
    tester,
  ) async {
    final container = await mountView(tester);
    final mine = (await container
        .read(equalizerProvider.notifier)
        .saveAs('Mine'))!;
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _tapMenu(tester, mine, 'Delete');
    expect(_state(container).presets.any((p) => p.id == mine.id), isFalse);
    expect(find.text('Deleted Mine'), findsOneWidget);
    // The Output section no longer carries its own Undo button. This frame's
    // notice host sits under the sheet's barrier, so close the sheet first.
    expect(find.widgetWithText(TextButton, 'Undo'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Undo'));
    await tester.pumpAndSettle();
    expect(_state(container).presets.any((p) => p.id == mine.id), isTrue);
    await tester.pump(const Duration(seconds: 10));
  }, skip: !sqliteAvailable);

  testWidgets('a page outside the shell still shows the delete toast', (
    tester,
  ) async {
    // The Mini Player fallback pushes the page above the shell's notices.
    final container = await mount(tester, home: const EqualizerScreen());
    final mine = (await container
        .read(equalizerProvider.notifier)
        .saveAs('Mine'))!;
    await tester.pumpAndSettle();
    await _tapMenu(tester, mine, 'Delete');
    expect(find.text('Deleted Mine'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  }, skip: !sqliteAvailable);

  for (final (size, scale) in const [
    (Size(390, 844), 2.0),
    (Size(834, 1112), 2.0),
    (Size(1280, 800), 1.0),
  ]) {
    testWidgets('lays out at $size, text $scale, without overflow', (
      tester,
    ) async {
      await mountView(
        tester,
        size: size,
        scale: scale,
        desktop: size.width > 1000,
      );
      expect(tester.takeException(), isNull);
      expect(_edit, findsOneWidget);
      await tester.ensureVisible(find.byType(EqOutputSection));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);
  }

  testWidgets('a rename still applies when the sheet closes under its dialog', (
    tester,
  ) async {
    final container = await mountView(
      tester,
      size: const Size(1280, 800),
      desktop: true,
    );
    final mine = (await container
        .read(equalizerProvider.notifier)
        .saveAs('Mine'))!;
    await tester.pumpAndSettle();
    await _tapMenu(tester, mine, 'Rename');
    await tester.enterText(find.byType(TextField), 'Renamed');
    // The sheet closes under the name dialog (the library unmounts).
    await _removeSheet(tester);
    expect(find.byType(EqPresetLibrary), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(_state(container).presets.map((p) => p.name), contains('Renamed'));
  }, skip: !sqliteAvailable);

  testWidgets('the import preview shows and saves after the sheet closed', (
    tester,
  ) async {
    final container = await mountView(
      tester,
      size: const Size(1280, 800),
      desktop: true,
    );
    await _openSheet(tester);
    await tester.tap(find.byTooltip('Import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste Settings'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'Preamp: -3 dB\nFilter 1: ON PK Fc 1000 Hz Gain 2 dB Q 1',
    );
    await _removeSheet(tester);
    await tester.tap(find.text('Preview Preset'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsWidgets);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_state(container).presets.length, 1);
  }, skip: !sqliteAvailable);

  testWidgets('Delete with a draft offers Save as New after the sheet closed', (
    tester,
  ) async {
    final container = await mountView(
      tester,
      size: const Size(1280, 800),
      desktop: true,
    );
    final notifier = container.read(equalizerProvider.notifier);
    final mine = (await notifier.saveAs('Mine'))!;
    await notifier.selectPreset(mine);
    await notifier.setConfiguration(
      _state(container).configuration.copyWith(preampDb: -4),
    );
    await tester.pumpAndSettle();
    expect(_state(container).hasDraft(mine.id), isTrue);
    await _tapMenu(tester, mine, 'Delete');
    expect(find.text('Save as New'), findsWidgets);
    await _removeSheet(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save as New'),
      ),
    );
    await tester.pumpAndSettle();
    // The name prompt opens even though the row that asked is gone.
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Kept');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(_state(container).presets.map((p) => p.name), contains('Kept'));
    expect(
      _state(container).presets.map((p) => p.id),
      isNot(contains(mine.id)),
    );
    await tester.pump(const Duration(seconds: 10));
  }, skip: !sqliteAvailable);

  testWidgets('closing the editor twice leaves the view on screen', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await tester.tap(_edit);
    await tester.pumpAndSettle();
    final state = tester.state<EqEditorScreenState>(
      find.byType(EqEditorScreen),
    );
    // Two closes before the exit transition ends: the second must not pop
    // the routes below the editor.
    await state.requestClose();
    await state.requestClose();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(EqualizerScreen), findsOneWidget);
    expect(find.byType(EqEditorScreen), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('Edit hides while the body shows a spinner', (tester) async {
    final container = await mountView(tester);
    expect(_edit, findsOneWidget);
    // A reload that still holds the old value: the body shows its spinner
    // (`when` does not skip a loading reload), so Edit must not float over it.
    final held = _state(container);
    // copyWithPrevious is how Riverpod itself builds a reload state; the
    // test needs exactly that state.
    // ignore: invalid_use_of_internal_member
    final reload = const AsyncLoading<EqState>().copyWithPrevious(
      AsyncData(held),
      isRefresh: false,
    );
    container.read(equalizerProvider.notifier).state = reload;
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_edit, findsNothing);
  }, skip: !sqliteAvailable);

  group('draft ghost curve', () {
    testWidgets('a draft over a saved preset draws the preset as a ghost', (
      tester,
    ) async {
      final container = await _mountDraft(tester);
      expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
      final ghost = _painter(tester).reference;
      expect(ghost, isNotNull);
      expect(ghost!.combined, isNotEmpty);
      expect(find.textContaining('(1 added)'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('no "(N added)" when the filter count is unchanged', (
      tester,
    ) async {
      await _mountDraft(tester, addFilter: false);
      expect(_painter(tester).reference, isNotNull);
      expect(find.textContaining('added'), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('no "(N added)" in Ten-band, whose summary shows no count', (
      tester,
    ) async {
      final container = await mountView(tester);
      await container
          .read(equalizerProvider.notifier)
          .changeMode(EqMode.tenBand);
      await tester.pumpAndSettle();
      expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
      expect(_painter(tester).reference, isNotNull);
      expect(find.textContaining('added'), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('a saved preset without a draft has no ghost', (tester) async {
      final container = await mountView(tester, configuration: _goldenCurve);
      await container.read(equalizerProvider.notifier).saveAs('Mine');
      await tester.pumpAndSettle();
      expect(
        _state(container).hasDraft(_state(container).workspaceId),
        isFalse,
      );
      expect(_painter(tester).reference, isNull);
      expect(find.textContaining('added'), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('the Custom workspace draws no ghost', (tester) async {
      final container = await mountView(tester, configuration: _goldenCurve);
      final controller = container.read(equalizerProvider.notifier);
      // Deleting the selected preset leaves its curve in Custom.
      final mine = (await controller.saveAs('Mine'))!;
      await controller.deletePreset(mine);
      await tester.pumpAndSettle();
      expect(_state(container).selectedPresetId, isNull);
      expect(_state(container).hasDraft(eqCustomWorkspace), isTrue);
      expect(_painter(tester).reference, isNull);
      expect(find.textContaining('added'), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('large text and light mode keep the summary line whole', (
      tester,
    ) async {
      await _mountDraft(tester, scale: 2, theme: buildLightTheme(Colors.teal));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('(1 added)'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('golden: the view with a draft, dark, 390', (tester) async {
      await _mountDraft(
        tester,
        theme: buildDarkTheme(defaultColorSchemeSeedColor),
      );
      await expectLater(
        find.byType(EqualizerScreen),
        matchesGoldenFile('goldens/eq_view_draft_dark_390.png'),
      );
    }, skip: !sqliteAvailable);
  });

  testWidgets('golden: the view, dark, 390', (tester) async {
    await mountView(
      tester,
      theme: buildDarkTheme(defaultColorSchemeSeedColor),
      configuration: _goldenCurve,
    );
    await expectLater(
      find.byType(EqualizerScreen),
      matchesGoldenFile('goldens/eq_view_dark_390.png'),
    );
  }, skip: !sqliteAvailable);

  testWidgets('golden: the view, light, 1280 settings pane', (tester) async {
    // The pane's page column at 1280 is 952 wide.
    await mountView(
      tester,
      size: const Size(952, 900),
      desktop: true,
      theme: buildLightTheme(Colors.teal),
      configuration: _goldenCurve,
    );
    await expectLater(
      find.byType(EqualizerScreen),
      matchesGoldenFile('goldens/eq_view_light_1280_pane.png'),
    );
  }, skip: !sqliteAvailable);
}

final _goldenCurve = EqConfiguration(
  mode: EqMode.advanced,
  enabled: true,
  preampDb: -3,
  filters: const [
    EqFilter(type: EqFilterType.lowShelf, frequencyHz: 105, gainDb: 5.5, q: .7),
    EqFilter(frequencyHz: 440, gainDb: -3.2, q: 2),
    EqFilter(frequencyHz: 3200, gainDb: 2.5, q: 1.4),
    EqFilter(
      type: EqFilterType.highShelf,
      frequencyHz: 9000,
      gainDb: -4,
      q: .7,
    ),
  ],
);
