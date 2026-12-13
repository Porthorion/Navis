import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_output_section.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';

import 'eq_test_harness.dart';

void main() {
  testWidgets('preset library works standalone: select, delete, close', (
    tester,
  ) async {
    var closed = 0;
    EqPreset? deleted;
    final container = await mount(
      tester,
      home: Scaffold(
        body: EqPresetLibrary(
          panel: true,
          close: () => closed++,
          onDeleted: (preset) => deleted = preset,
        ),
      ),
    );
    final controller = container.read(equalizerProvider.notifier);
    final mine = (await controller.saveAs('Mine'))!;
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('eq-preset-${mine.id}')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-autoeq')), findsOneWidget);

    await tester.tap(find.byTooltip('Close Presets'));
    expect(closed, 1);

    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('eq-preset-${mine.id}')),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deleted?.id, mine.id);
    expect(find.byKey(ValueKey('eq-preset-${mine.id}')), findsNothing);
  });

  testWidgets('output section works standalone: reset and undo delete', (
    tester,
  ) async {
    var undone = 0;
    final container = await mount(
      tester,
      home: Scaffold(
        body: EqOutputSection(
          deletedPreset: EqPreset(
            id: 'gone',
            name: 'Gone',
            configuration: EqConfiguration.flat(mode: EqMode.advanced),
          ),
          onUndoDelete: () => undone++,
        ),
      ),
    );
    expect(find.text('Output Settings'), findsOneWidget);
    expect(find.text('Automatic Headroom'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(
      container
          .read(equalizerProvider)
          .requireValue
          .presets
          .any((p) => p.id == 'gone'),
      isTrue,
    );

    await tester.ensureVisible(find.text('Reset to Flat'));
    await tester.tap(find.text('Reset to Flat'));
    await tester.pumpAndSettle();
    expect(
      container.read(equalizerProvider).requireValue.configuration.filters,
      isEmpty,
    );
  });

  testWidgets('Undo in the Output Settings sheet goes away once restored', (
    tester,
  ) async {
    final container = await mountView(tester);
    final mine = (await container
        .read(equalizerProvider.notifier)
        .saveAs('Mine'))!;
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('eq-preset-picker')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is EqPresetMenu && w.preset.id == mine.id,
        ),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(195, 20)); // the sheet's barrier
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-output')));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(
      container
          .read(equalizerProvider)
          .requireValue
          .presets
          .any((p) => p.id == mine.id),
      isTrue,
    );
  });
}
