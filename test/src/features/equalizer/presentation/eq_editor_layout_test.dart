import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_menu_picker.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_top_bar.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_editor.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

Finder _key(String key) => find.byKey(ValueKey(key));
EqState _state(ProviderContainer c) => c.read(equalizerProvider).requireValue;

final _golden = EqConfiguration(
  mode: EqMode.advanced,
  enabled: true,
  preampDb: -3,
  filters: const [
    EqFilter(type: EqFilterType.lowShelf, frequencyHz: 105, gainDb: 5.5, q: .7),
    EqFilter(frequencyHz: 440, gainDb: -3.2, q: 2),
    EqFilter(frequencyHz: 640, gainDb: -.8, q: 1.4),
    EqFilter(frequencyHz: 3200, gainDb: 2.5, q: 1.4),
    EqFilter(
      type: EqFilterType.highShelf,
      frequencyHz: 9000,
      gainDb: -4,
      q: .7,
    ),
  ],
);

void main() {
  zeroBands();
  testWidgets('the top bar reads Close, title, mode, Undo, Redo, Save', (
    tester,
  ) async {
    await mount(tester);
    expect(
      find.descendant(
        of: find.byType(EqEditorTopBar),
        matching: find.byType(EqModeSelector),
      ),
      findsOneWidget,
    );
    double x(String key) => tester.getCenter(_key(key)).dx;
    expect(x('eq-editor-close'), lessThan(x('eq-editor-title')));
    expect(x('eq-editor-title'), lessThan(x('eq-undo')));
    expect(x('eq-undo'), lessThan(x('eq-redo')));
    expect(x('eq-redo'), lessThan(x('eq-save')));
    // The mode sits under the title, and no separate action bar is left.
    expect(
      tester.getRect(_key('eq-mode-selector')).top,
      greaterThanOrEqualTo(tester.getRect(_key('eq-editor-title')).bottom - 1),
    );
    // With an old draft the overflow menu takes the Save label's room.
    expect(find.byTooltip('Save'), findsOneWidget);
    expect(find.text('Discard'), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets(
    'Save follows the preset identity and drops its label when narrow',
    (tester) async {
      final container = await mount(tester, size: const Size(320, 700));
      expect(find.text('Save'), findsNothing);
      expect(find.byTooltip('Save'), findsOneWidget);
      await container.read(equalizerProvider.notifier).discardChanges();
      await tester.pumpAndSettle();
      expect(_key('eq-save'), findsNothing);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'the docked panel collapses to cells and a summary, then expands',
    (tester) async {
      await mount(tester, configuration: _golden);
      for (final parameter in ['frequency', 'gain', 'q']) {
        expect(_key('eq-input-$parameter'), findsOneWidget);
      }
      expect(find.byType(EqParameterCell), findsNWidgets(3));
      expect(find.textContaining('Low Shelf'), findsWidgets);
      expect(find.text('Filter Type'), findsNothing);
      expect(_key('eq-add-band'), findsNothing);
      expect(_key('eq-graph-q'), findsNothing);
      await expandPanel(tester);
      expect(find.text('Filter Type'), findsOneWidget);
      expect(_key('eq-add-band'), findsOneWidget);
      expect(_key('eq-graph-q'), findsOneWidget);
      expect(find.byType(EqParameterCell), findsNWidgets(3));
      await tester.tap(_key('eq-band-panel-toggle'));
      await tester.pumpAndSettle();
      expect(_key('eq-add-band'), findsNothing);
      // The handle drags: up expands, down collapses.
      await tester.fling(_key('eq-panel-handle'), const Offset(0, -200), 800);
      await tester.pumpAndSettle();
      expect(_key('eq-add-band'), findsOneWidget);
      await tester.fling(_key('eq-panel-handle'), const Offset(0, 200), 800);
      await tester.pumpAndSettle();
      expect(_key('eq-add-band'), findsNothing);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('the filter type is a 56 dp menu field that applies the choice', (
    tester,
  ) async {
    final container = await mount(tester, configuration: _golden);
    await expandPanel(tester);
    expect(find.byType(DropdownButtonFormField<EqFilterType>), findsNothing);
    final field = find.byType(NavisMenuPicker<EqFilterType>);
    expect(field, findsOneWidget);
    expect(tester.getSize(field).height, 56);
    final before = _state(container).configuration.filters.first.type;
    expect(before, EqFilterType.lowShelf);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(
      find.byType(MenuItemButton),
      findsNWidgets(EqFilterType.values.length),
    );
    await tester.tap(find.widgetWithText(MenuItemButton, 'Notch'));
    await tester.pumpAndSettle();
    expect(
      _state(container).configuration.filters.first.type,
      EqFilterType.notch,
    );
  }, skip: !sqliteAvailable);

  testWidgets('fixed layouts fix Frequency and Q in the cells', (tester) async {
    await mount(tester, configuration: eqFixedFixture());
    for (final parameter in ['frequency', 'q']) {
      expect(
        find.descendant(
          of: _key('eq-input-$parameter'),
          matching: find.textContaining('Fixed'),
        ),
        findsOneWidget,
      );
    }
    await tester.tap(_key('eq-input-frequency'));
    await tester.pumpAndSettle();
    expect(_key('eq-edit-frequency'), findsNothing);
    await expandPanel(tester);
    expect(find.text('Edit in Advanced'), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets(
    'typing a number swaps the panel, Cancel and Done take the top bar',
    (tester) async {
      final container = await mount(tester, configuration: _golden);
      await tester.tap(_key('eq-input-gain'));
      await tester.pumpAndSettle();
      expect(find.byType(EqNumberEditor), findsOneWidget);
      expect(find.byType(EqParameterCell), findsNothing);
      expect(find.byType(EqGraphEditor), findsOneWidget);
      expect(_key('eq-undo'), findsNothing);
      expect(_key('eq-number-cancel'), findsOneWidget);
      await tester.enterText(_key('eq-edit-gain'), '-2');
      await tester.tap(_key('eq-number-done'));
      await tester.pumpAndSettle();
      expect(find.byType(EqNumberEditor), findsNothing);
      expect(find.byType(EqParameterCell), findsNWidgets(3));
      expect(_key('eq-undo'), findsOneWidget);
      expect(_state(container).configuration.filters[0].gainDb, -2);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('leaving the editor mid-number tears down without errors', (
    tester,
  ) async {
    final container = await mount(tester, configuration: _golden);
    await tester.tap(_key('eq-input-gain'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('eq-edit-gain'), '-2');
    await tester.pumpAndSettle();
    // dispose() restores the engine through the controller's 33 ms preview
    // drain; a test must unmount and let that timer fire before it ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    // The typed value was only a preview: nothing reached the saved curve.
    expect(_state(container).configuration.filters[0].gainDb, 5.5);
  }, skip: !sqliteAvailable);

  testWidgets('landscape and desktop keep the side-by-side inspector', (
    tester,
  ) async {
    for (final (size, desktop) in [
      (const Size(844, 390), false),
      (const Size(1280, 900), true),
    ]) {
      await mount(tester, size: size, desktop: desktop, configuration: _golden);
      expect(_key('eq-band-panel'), findsNothing);
      expect(find.byType(EqParameterCell), findsNothing);
      expect(_key('eq-input-frequency'), findsOneWidget);
      expect(
        tester.getRect(find.byType(EqGraphEditor)).right,
        lessThan(tester.getRect(_key('eq-band-controls')).left),
      );
      expect(tester.takeException(), isNull);
    }
  }, skip: !sqliteAvailable);

  testWidgets('resizing the window 1280 to 740 and back keeps the editor', (
    tester,
  ) async {
    await mount(
      tester,
      size: const Size(1280, 900),
      desktop: true,
      configuration: _golden,
    );
    expect(_key('eq-band-panel'), findsNothing);
    setAdaptiveTestViewport(tester, const Size(740, 900));
    await tester.pumpAndSettle();
    expect(_key('eq-band-panel'), findsOneWidget);
    expect(find.byType(EqEditorScreen), findsOneWidget);
    setAdaptiveTestViewport(tester, const Size(1280, 900));
    await tester.pumpAndSettle();
    expect(_key('eq-band-panel'), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('rotating keeps the number editor and its text', (tester) async {
    await mount(tester, configuration: _golden);
    await tester.tap(_key('eq-input-gain'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('eq-edit-gain'), '-1.5');
    setAdaptiveTestViewport(tester, const Size(844, 390));
    await tester.pumpAndSettle();
    expect(find.byType(EqNumberEditor), findsOneWidget);
    expect(find.text('-1.5'), findsOneWidget);
    await tester.tap(_key('eq-number-cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('the number editor at 320 wide and text 2.0 does not overflow', (
    tester,
  ) async {
    await mount(
      tester,
      size: const Size(320, 700),
      scale: 2,
      configuration: _golden,
    );
    await tester.tap(_key('eq-input-gain'));
    await tester.pumpAndSettle();
    expect(_key('eq-number-cancel'), findsOneWidget);
    expect(_key('eq-number-done'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final done = tester.getRect(_key('eq-number-done'));
    expect(done.right, lessThanOrEqualTo(320));
    expect(
      tester.getRect(_key('eq-number-cancel')).right,
      lessThanOrEqualTo(done.left),
    );
    // Unmount mid-number so dispose()'s preview restore can drain.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  }, skip: !sqliteAvailable);

  testWidgets('a user preset edit shows Save and a menu with Save as New and '
      'Discard Draft', (tester) async {
    final container = await mount(tester, configuration: _golden);
    await container.read(equalizerProvider.notifier).saveAs('Mine');
    await container
        .read(equalizerProvider.notifier)
        .setConfiguration(_golden.copyWith(preampDb: -6));
    await tester.pumpAndSettle();
    expect(_key('eq-save'), findsOneWidget);
    expect(find.byTooltip('Save'), findsOneWidget);
    await tester.tap(_key('eq-draft-menu'));
    await tester.pumpAndSettle();
    expect(_key('eq-save-as-new'), findsOneWidget);
    expect(_key('eq-discard-draft'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('the Save button and menu fit 320 dp at 2x text', (tester) async {
    final container = await mount(
      tester,
      size: const Size(320, 700),
      scale: 2,
      configuration: _golden,
    );
    await container.read(equalizerProvider.notifier).saveAs('Mine');
    await container
        .read(equalizerProvider.notifier)
        .setConfiguration(_golden.copyWith(preampDb: -6));
    await tester.pumpAndSettle();
    expect(_key('eq-save'), findsOneWidget);
    expect(_key('eq-draft-menu'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('every top bar and panel control is a 48 dp target', (
    tester,
  ) async {
    await mount(tester, configuration: _golden);
    void expectTargets() {
      for (final key in [
        'eq-editor-close',
        'eq-undo',
        'eq-redo',
        'eq-save',
        'eq-mode-selector',
        'eq-input-frequency',
        'eq-input-gain',
        'eq-input-q',
        'eq-band-panel-toggle',
      ]) {
        final finder = _key(key);
        if (finder.evaluate().isEmpty) continue;
        final size = tester.getSize(finder);
        expect(size.height, greaterThanOrEqualTo(47.9), reason: key);
        expect(size.width, greaterThanOrEqualTo(47.9), reason: key);
      }
    }

    expectTargets();
    await expandPanel(tester);
    expectTargets();
  }, skip: !sqliteAvailable);

  testWidgets('right-to-left mirrors the top bar and the chips', (
    tester,
  ) async {
    await mount(
      tester,
      configuration: _golden,
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: EqNoticeFrame(child: EqEditorScreen()),
      ),
    );
    expect(
      tester.getCenter(_key('eq-editor-close')).dx,
      greaterThan(tester.getCenter(_key('eq-save')).dx),
    );
    expect(
      tester.getCenter(_key('eq-band-chip-0')).dx,
      greaterThan(tester.getCenter(_key('eq-band-chip-1')).dx),
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets(
    'a Resume Editing session with no new change can still discard the draft',
    (tester) async {
      final container = await mount(tester, configuration: _golden);
      expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
      // No curve change since open: Close would not ask, so the menu does.
      await tester.tap(_key('eq-draft-menu'));
      await tester.pumpAndSettle();
      await tester.tap(_key('eq-discard-draft'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Discard Changes'));
      await tester.pumpAndSettle();
      final state = _state(container);
      expect(state.hasDraft(state.workspaceId), isFalse);
      expect(_key('eq-draft-menu'), findsNothing);
      // The discarded draft is gone for good: a later edit and Discard goes
      // back to the saved preset, not to the draft that was thrown away.
      final saved = state.configuration;
      final filters = [...saved.filters];
      filters[0] = filters[0].copyWith(gainDb: filters[0].gainDb + 1);
      await container
          .read(equalizerProvider.notifier)
          .setConfiguration(saved.copyWith(filters: filters));
      await tester.pumpAndSettle();
      await tester.tap(_key('eq-editor-close'));
      await tester.pumpAndSettle();
      await tester.tap(_key('eq-close-discard'));
      await tester.pumpAndSettle();
      expect(sameEqCurve(_state(container).configuration, saved), isTrue);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('Close and Discard in a Resume session leaves no undo history', (
    tester,
  ) async {
    final container = await mount(tester, configuration: _golden);
    final controller = container.read(equalizerProvider.notifier);
    final opened = _state(container).configuration;
    for (final delta in [1, 2]) {
      final filters = [...opened.filters];
      filters[0] = filters[0].copyWith(
        gainDb: opened.filters[0].gainDb + delta,
      );
      await controller.setConfiguration(opened.copyWith(filters: filters));
    }
    await tester.pumpAndSettle();
    expect(controller.canUndo, isTrue);
    await tester.tap(_key('eq-editor-close'));
    await tester.pumpAndSettle();
    await tester.tap(_key('eq-close-discard'));
    await tester.pumpAndSettle();
    expect(sameEqCurve(_state(container).configuration, opened), isTrue);
    // The discarded edits must not come back through Undo.
    expect(controller.canUndo, isFalse);
    await controller.undo();
    expect(sameEqCurve(_state(container).configuration, opened), isTrue);
  }, skip: !sqliteAvailable);

  testWidgets('golden: the editor, dark, 390', (tester) async {
    await mount(
      tester,
      theme: buildDarkTheme(defaultColorSchemeSeedColor),
      configuration: _golden,
    );
    await expectLater(
      find.byType(EqEditorScreen),
      matchesGoldenFile('goldens/eq_editor_dark_390.png'),
    );
  }, skip: !sqliteAvailable);

  testWidgets('golden: the editor, dark, 1280', (tester) async {
    await mount(
      tester,
      size: const Size(1280, 900),
      desktop: true,
      theme: buildDarkTheme(defaultColorSchemeSeedColor),
      configuration: _golden,
    );
    await expectLater(
      find.byType(EqEditorScreen),
      matchesGoldenFile('goldens/eq_editor_dark_1280.png'),
    );
  }, skip: !sqliteAvailable);
}

void zeroBands() {
  testWidgets('an Advanced preset with no bands can still add one', (
    tester,
  ) async {
    await mount(
      tester,
      configuration: EqConfiguration(mode: EqMode.advanced, filters: const []),
    );
    expect(_key('eq-add-band'), findsOneWidget);
    await tester.tap(_key('eq-add-band'));
    await tester.pumpAndSettle();
    expect(find.byType(EqParameterCell), findsNWidgets(3));
  }, skip: !sqliteAvailable);
}
