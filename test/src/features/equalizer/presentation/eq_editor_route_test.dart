import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_geometry.dart';
import 'package:navis/src/providers/app_providers.dart';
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
  testWidgets('Edit opens the editor over the whole window', (tester) async {
    // Not desktop: the desktop shell edits inside the page (EQ3-D D2).
    await mountView(tester, size: const Size(1280, 900));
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
    expect(find.text('Edit a Copy'), findsOneWidget);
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
    expect(find.text('Edit a Copy'), findsOneWidget);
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

  testWidgets('Back while a handle is held keeps the gain it asked about', (
    tester,
  ) async {
    final container = await mountView(tester, size: const Size(1280, 900));
    // Advanced keeps the graph canvas; Simple would show faders.
    final saved = _state(container).configuration;
    await tester.pumpAndSettle();
    await _open(tester);
    final plot = tester.getRect(find.byKey(const ValueKey('eq-graph-plot')));
    final handle =
        plot.topLeft +
        EqGraphGeometry.inside(plot.size).handle(saved.filters.first);
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    // System Back while the pointer is still down: the pending drag is ended
    // first, so it counts as an edit and the dialog asks.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    final asked = _state(container).configuration.filters.first.gainDb;
    expect(asked, greaterThan(saved.filters.first.gainDb));
    // The finger keeps moving behind the dialog: that must not change what the
    // dialog is asking about.
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    final dragged = _state(container).configuration.filters.first.gainDb;
    expect(dragged, asked);
    final stored = (await container.read(eqRepositoryProvider).load())
        .configuration
        .filters
        .first
        .gainDb;
    expect(stored, dragged);
  }, skip: !sqliteAvailable);

  testWidgets('a small touch drag moves the handle at the device touch slop', (
    tester,
  ) async {
    // RawGestureDetector skips MediaQuery gesture settings unless set by hand.
    final container = await mountView(
      tester,
      size: const Size(1280, 900),
      gestureSettings: const DeviceGestureSettings(touchSlop: 4),
    );
    final saved = _state(container).configuration;
    await _open(tester);
    final plot = tester.getRect(find.byKey(const ValueKey('eq-graph-plot')));
    final handle =
        plot.topLeft +
        EqGraphGeometry.inside(plot.size).handle(saved.filters.first);
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, -4));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -6));
    await tester.pump();
    // The move that wins the arena only starts the drag; this one updates it.
    await gesture.moveBy(const Offset(0, -6));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      _state(container).configuration.filters.first.gainDb,
      isNot(saved.filters.first.gainDb),
    );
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
    await container.read(equalizerProvider.notifier).setEnabled(enabled: false);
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

  bool undoEnabled(WidgetTester tester) =>
      tester
          .widget<IconButton>(find.byKey(const ValueKey('eq-undo')))
          .onPressed !=
      null;

  testWidgets(
    'Discard in a Custom Resume Editing session also drops that session Undo',
    (tester) async {
      final container = await mountView(tester);
      // Seed an unnamed Custom workspace (no preset selected), then reload.
      await container
          .read(eqRepositoryProvider)
          .saveConfiguration(
            configuration: eqPrecisionFixture,
            selectedPresetId: null,
            originPresetId: null,
          );
      container.invalidate(equalizerProvider);
      await container.read(equalizerProvider.future);
      await tester.pumpAndSettle();
      final controller = container.read(equalizerProvider.notifier);
      expect(_state(container).selected, isNull); // Custom workspace
      await _nudge(container); // the older draft: gain 6
      final older = _state(container).configuration;
      await tester.pumpAndSettle();
      await _open(tester);
      await _setGain(container, -4);
      await tester.pumpAndSettle();
      expect(undoEnabled(tester), isTrue);
      await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eq-close-discard')));
      await tester.pumpAndSettle();
      expect(_state(container).configuration.filters, older.filters);
      expect(controller.canUndo, isFalse);
      expect(controller.canRedo, isFalse);
      // Reopen: the top bar shows Undo disabled, nothing to re-apply.
      await _open(tester);
      expect(undoEnabled(tester), isFalse);
      expect(_state(container).configuration.filters, older.filters);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'Discard in a preset Resume Editing session never applies the saved preset',
    (tester) async {
      final container = await mountView(tester);
      final controller = container.read(equalizerProvider.notifier);
      await controller.discardChanges();
      final saved = _state(container).configuration;
      await _nudge(container); // the older draft: gain 6
      final older = _state(container).configuration;
      await tester.pumpAndSettle();
      await _open(tester);
      await _setGain(container, -4);
      await controller.changeMode(EqMode.tenBand); // a mode first visited now
      await controller.changeMode(older.mode);
      await tester.pumpAndSettle();
      expect(undoEnabled(tester), isTrue);
      final seen = <EqConfiguration>[];
      container.listen(equalizerProvider, (_, next) {
        final value = next.asData?.value;
        if (value != null) seen.add(value.configuration);
      });
      await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eq-close-discard')));
      await tester.pumpAndSettle();
      expect(_state(container).configuration.filters, older.filters);
      expect(controller.canUndo, isFalse);
      expect(controller.canRedo, isFalse);
      expect(_state(container).workspace.curves.keys, [older.mode]);
      expect(
        seen.any((c) => sameEqCurve(c, saved) && !sameEqCurve(c, older)),
        isFalse,
        reason: 'the saved preset curve must never be applied in between',
      );
    },
    skip: !sqliteAvailable,
  );

  testWidgets('the curve is one button with the response and an edit hint', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    final node = tester.getSemantics(find.byKey(const ValueKey('eq-curve')));
    expect(node.label, contains('Configured frequency response'));
    expect(node.value, isNotEmpty);
    expect(node.hint, 'Double-tap to edit');
    expect(node.flagsCollection.isButton, isTrue);
    handle.dispose();
  }, skip: !sqliteAvailable);

  testWidgets('the switch is one node; the selector names the preset', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    final name = _state(container).displayName('Custom');
    final node = tester.getSemantics(find.byKey(const ValueKey('eq-enable')));
    expect(node.label, contains('Enable'));
    expect(find.bySemanticsLabel('Preset, $name'), findsOneWidget);
    handle.dispose();
  }, skip: !sqliteAvailable);

  testWidgets('two presses of Edit in one frame push one editor', (
    tester,
  ) async {
    await mountView(tester);
    final press = tester
        .widget<FilledButton>(find.byKey(const ValueKey('eq-edit')))
        .onPressed!;
    press();
    press();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('diagnostics open while the editor exists is refused', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('navis_eq_route_test_');
    addTearDown(() => root.deleteSync(recursive: true));
    final diagnostics = DiagnosticsPresentationController(
      artifactRoot: root,
      frameWaiter: () => tester.pumpAndSettle(),
    );
    await mountView(tester, wrap: diagnostics.wrap);
    await diagnostics.activateEqualizerControl(action: 'open');
    await expectLater(
      diagnostics.activateEqualizerControl(action: 'open'),
      throwsA(isA<DiagnosticsPresentationUnavailable>()),
    );
    expect(find.byType(EqEditorScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('diagnostics close needs keep or discard when it would ask', (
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
    await diagnostics.activateEqualizerControl(action: 'open');
    await _nudge(container);
    await tester.pumpAndSettle();
    for (final value in <String?>[null, 'maybe']) {
      Object? error;
      try {
        await diagnostics.activateEqualizerControl(
          action: 'close',
          value: value,
        );
      } on Object catch (e) {
        error = e;
      }
      expect(error, isA<FormatException>());
      expect(_dialog, findsNothing);
      expect(find.byType(EqEditorScreen), findsOneWidget);
    }
    await diagnostics.activateEqualizerControl(action: 'close', value: 'keep');
    expect(find.byType(EqEditorScreen), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('closing the editor closes a dialog on top and the editor', (
    tester,
  ) async {
    final container = await mountView(tester);
    await container.read(equalizerProvider.notifier).discardChanges();
    await tester.pumpAndSettle();
    await _open(tester);
    final context = tester.element(find.byType(EqEditorScreen));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('on top')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('on top'), findsOneWidget);
    await tester
        .state<EqEditorScreenState>(find.byType(EqEditorScreen))
        .requestClose();
    await tester.pumpAndSettle();
    expect(find.byType(EqEditorScreen), findsNothing);
    expect(find.text('on top'), findsNothing);
    expect(_state(container).hasDraft(_state(container).workspaceId), isFalse);
  }, skip: !sqliteAvailable);

  testWidgets('a notice shown from the editor context reaches its host', (
    tester,
  ) async {
    await mountView(tester);
    await _open(tester);
    showAppNotice(
      tester.element(find.byType(EqEditorScreen)),
      message: 'From the editor',
    );
    await tester.pump();
    expect(find.text('From the editor'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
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
    expect(find.text('Edit a Copy'), findsOneWidget);
    await expectLater(
      diagnostics.activateEqualizerControl(action: 'close'),
      throwsA(isA<DiagnosticsPresentationUnavailable>()),
    );
  }, skip: !sqliteAvailable);
}
