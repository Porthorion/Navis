import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_editor.dart';
import 'package:navis/src/utils/diagnostics_presentation_controller.dart';

import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('eq-edit')));
  await tester.pumpAndSettle();
}

EqState _state(ProviderContainer c) => c.read(equalizerProvider).requireValue;

Future<void> _nudge(ProviderContainer c) async {
  await _setGain(c, 6);
}

Future<void> _setGain(ProviderContainer c, double gain) async {
  final config = _state(c).configuration;
  final filters = [...config.filters];
  filters[0] = filters[0].copyWith(gainDb: gain);
  await c
      .read(equalizerProvider.notifier)
      .setConfiguration(config.copyWith(filters: filters));
}

Finder get _dialog => find.text('Discard Changes?');

void main() {
  testWidgets('the view shows a read-only curve, Edit, Presets and Output', (
    tester,
  ) async {
    await mountView(tester);
    final graph = tester.widget<EqGraphEditor>(find.byType(EqGraphEditor));
    expect(graph.readOnly, isTrue);
    expect(find.byKey(const ValueKey('eq-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-preset-picker')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-output')), findsOneWidget);
    expect(find.byTooltip('Output Settings'), findsNothing);
    expect(find.byType(EqEditorScreen), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('Edit opens the editor over the whole window', (tester) async {
    await mountView(tester, size: const Size(1280, 900), desktop: true);
    await _open(tester);
    expect(find.byType(EqEditorScreen), findsOneWidget);
    expect(tester.getSize(find.byType(EqEditorScreen)), const Size(1280, 900));
  }, skip: !sqliteAvailable);

  testWidgets('Resume Editing shows iff a draft exists', (tester) async {
    final container = await mountView(tester);
    expect(find.text('Resume Editing'), findsOneWidget);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    expect(find.text('Resume Editing'), findsNothing);
    expect(find.text('Edit'), findsOneWidget);
    await _open(tester);
    await _nudge(container);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(find.text('Resume Editing'), findsOneWidget);
    expect(_state(container).configuration.filters.first.gainDb, 6);
  }, skip: !sqliteAvailable);

  testWidgets('Discard returns to the saved curve and the view says Edit', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    final saved = _state(container).configuration;
    await tester.pumpAndSettle();
    await _open(tester);
    await _nudge(container);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-close-discard')));
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(find.text('Edit'), findsOneWidget);
    expect(_state(container).configuration.filters, saved.filters);
  }, skip: !sqliteAvailable);

  testWidgets('Keep Editing leaves the editor open with its edits', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _open(tester);
    await _nudge(container);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-close-keep-editing')));
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsOneWidget);
    expect(_dialog, findsNothing);
    expect(_state(container).configuration.filters.first.gainDb, 6);
  }, skip: !sqliteAvailable);

  testWidgets('a second Close while the dialog is pending adds no dialog', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _open(tester);
    await _nudge(container);
    await tester.pumpAndSettle();
    final state = tester.state<EqEditorScreenState>(
      find.byType(EqEditorScreen),
    );
    final first = state.requestClose();
    final second = state.requestClose();
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('eq-close-keep-editing')));
    await tester.pumpAndSettle();
    await Future.wait([first, second]);
    expect(find.byType(EqEditorScreen), findsOneWidget);
    expect(_dialog, findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('Close persists a drag that is still in flight', (tester) async {
    final container = await mountView(
      tester,
      size: const Size(1280, 900),
      desktop: true,
    );
    await container.read(equalizerProvider.notifier).discardChanges();
    final saved = _state(container).configuration;
    await tester.pumpAndSettle();
    await _open(tester);
    final screen = tester.state<EqEditorScreenState>(
      find.byType(EqEditorScreen),
    );
    screen.dragBand(0, 0, -60);
    await tester.pump();
    final closing = screen.requestClose(answer: 'keep');
    await tester.pumpAndSettle();
    await closing;
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    final value = _state(container);
    expect(value.configuration.filters, isNot(saved.filters));
    expect(value.hasDraft(value.workspaceId), isTrue);
  }, skip: !sqliteAvailable);

  testWidgets('Back during exact entry cancels the entry, then closes', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    final saved = _state(container).configuration;
    await tester.pumpAndSettle();
    await _open(tester);
    tester
        .state<EqEditorScreenState>(find.byType(EqEditorScreen))
        .editNumber('gain');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-edit-gain')), findsNothing);
    expect(_state(container).configuration, saved);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('system Back asks only after a curve edit, not for the switch', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _open(tester);
    // Unchanged: Back closes at once.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(_dialog, findsNothing);
    // Only the enable switch moved: still no dialog.
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('eq-enable')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(_dialog, findsNothing);
    // A curve edit: Back shows the dialog.
    await _open(tester);
    await _nudge(container);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    expect(find.byType(EqEditorScreen), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('Escape on the editor asks through the same dialog', (
    tester,
  ) async {
    final container = await mountView(
      tester,
      size: const Size(1280, 900),
      desktop: true,
    );
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _open(tester);
    await _nudge(container);
    await tester.pumpAndSettle();
    // The shell's Escape handler pops the root navigator with maybePop.
    await Navigator.of(
      tester.element(find.byType(EqEditorScreen)),
      rootNavigator: true,
    ).maybePop();
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  }, skip: !sqliteAvailable);

  testWidgets('Discard in a Resume Editing session restores the older draft', (
    tester,
  ) async {
    final container = await mountView(tester);
    final controller = container.read(equalizerProvider.notifier);
    await controller.discardChanges();
    await _nudge(container); // the older draft: gain 6
    final older = _state(container).configuration;
    await tester.pumpAndSettle();
    expect(find.text('Resume Editing'), findsOneWidget);
    await _open(tester);
    await _setGain(container, -4);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-close-discard')));
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(find.text('Resume Editing'), findsOneWidget);
    expect(_state(container).configuration.filters, older.filters);
  }, skip: !sqliteAvailable);

  testWidgets('diagnostics open, edit and close round trip the editor', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('navis_eq_route_test_');
    addTearDown(() => root.deleteSync(recursive: true));
    final diagnostics = DiagnosticsPresentationController(
      artifactRoot: root,
      frameWaiter: () => tester.pumpAndSettle(),
    );
    final container = await mountView(tester, wrap: diagnostics.wrap);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    // Editing actions are unavailable until the editor is open.
    await expectLater(
      diagnostics.activateEqualizerControl(action: 'selectBand'),
      throwsA(isA<DiagnosticsPresentationUnavailable>()),
    );
    await diagnostics.activateEqualizerControl(action: 'open');
    expect(find.byType(EqEditorScreen), findsOneWidget);
    await diagnostics.activateEqualizerControl(action: 'selectBand', index: 1);
    await _nudge(container);
    await diagnostics.activateEqualizerControl(
      action: 'close',
      value: 'discard',
    );
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(find.text('Edit'), findsOneWidget);
    await expectLater(
      diagnostics.activateEqualizerControl(action: 'close'),
      throwsA(isA<DiagnosticsPresentationUnavailable>()),
    );
  }, skip: !sqliteAvailable);
}
