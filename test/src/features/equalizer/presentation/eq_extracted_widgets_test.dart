import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_output_section.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';

import 'eq_test_harness.dart';

void main() {
  testWidgets('preset library works standalone: select, delete', (
    tester,
  ) async {
    EqPreset? deleted;
    final container = await mount(
      tester,
      home: Scaffold(
        body: SingleChildScrollView(
          child: EqPresetLibrary(onDeleted: (preset) => deleted = preset),
        ),
      ),
    );
    final controller = container.read(equalizerProvider.notifier);
    final mine = (await controller.saveAs('Mine'))!;
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('eq-preset-${mine.id}')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-autoeq')), findsOneWidget);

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

  testWidgets('output section works standalone: reset to flat', (tester) async {
    final container = await mount(
      tester,
      home: const Scaffold(
        body: SingleChildScrollView(child: EqOutputSection()),
      ),
    );
    expect(find.text('Automatic Headroom'), findsOneWidget);
    expect(find.text('Output Settings'), findsNothing);

    await tester.ensureVisible(find.text('Reset to Flat'));
    await tester.tap(find.text('Reset to Flat'));
    await tester.pumpAndSettle();
    expect(
      container.read(equalizerProvider).requireValue.configuration.filters,
      isEmpty,
    );
  });
}
