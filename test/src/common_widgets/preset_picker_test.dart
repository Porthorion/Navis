import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/preset_picker.dart';

const _labels = PresetPickerLabels(
  picker: 'Preset',
  custom: 'Custom',
  actions: 'Preset actions',
  saveNew: 'Save as new',
  rename: _rename,
  delete: _delete,
  deleteConfirm: _confirm,
  renameTitle: 'Rename preset',
  nameField: 'Preset Name',
  cancel: 'Cancel',
  save: 'Save',
  deleteAction: 'Delete',
  discard: 'Discard',
  discardTitle: 'Discard changes?',
  discardConfirm: _discard,
);

String _rename(String name) => 'Rename "$name"…';
String _delete(String name) => 'Delete "$name"';
String _confirm(String name) => 'Delete "$name"?';
String _discard(String name) => 'Back to "$name"?';

const _entries = [
  PresetPickerEntry(id: 'none', label: 'Normal', icon: Icons.restart_alt),
  PresetPickerEntry(id: 'a', label: 'Alpha'),
  PresetPickerEntry(
    id: 'b',
    label: 'Beta',
    enabled: false,
    disabledReason: 'Not available here',
  ),
];

Finder _key(String name) => find.byKey(ValueKey<String>('test$name'));

void main() {
  final calls = <String>[];
  String? saveError;

  setUp(() {
    calls.clear();
    saveError = null;
  });

  Future<void> pump(
    WidgetTester tester, {
    String? selectedId,
    String? updateId,
    String? manageId,
    bool enabled = true,
    bool withUpdate = true,
    bool withDiscard = true,
    List<PresetPickerEntry> entries = _entries,
    double width = 800,
    double textScale = 1,
  }) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SizedBox(
          width: width,
          child: PresetPicker(
            keyPrefix: 'test',
            entries: entries,
            selectedId: selectedId,
            updateId: updateId,
            manageId: manageId,
            enabled: enabled,
            icon: Icons.speed,
            labels: _labels,
            onSelect: (id) async => calls.add('select $id'),
            onSaveNew: (name) async {
              calls.add('save $name');
              return saveError;
            },
            onUpdate: withUpdate ? (id) async => calls.add('update $id') : null,
            onDiscard: withDiscard
                ? (id) async => calls.add('discard $id')
                : null,
            onRename: (id, name) async {
              calls.add('rename $id $name');
              return saveError;
            },
            onDelete: (id) async => calls.add('delete $id'),
          ),
        ),
      ),
    ),
  );

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(_key('Actions'));
    await tester.pumpAndSettle();
  }

  Future<void> menuAction(WidgetTester tester, String name) async {
    await openMenu(tester);
    await tester.tap(_key(name));
    await tester.pumpAndSettle();
  }

  /// The value the pill reads ("Preset: Alpha" shows "Alpha").
  String shown(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: _key('Dropdown'),
          matching: find.byWidgetPredicate(
            (w) => w is Text && w.textSpan != null,
          ),
        ),
      )
      .textSpan!
      .toPlainText()
      .replaceFirst('Preset: ', '');

  group('edited preset', () {
    testWidgets('reads <name>* while edited, plain Custom without an origin', (
      tester,
    ) async {
      await pump(tester, updateId: 'a');
      expect(shown(tester), 'Alpha*');
      await pump(tester);
      await tester.pumpAndSettle();
      expect(shown(tester), 'Custom');
      await pump(tester, selectedId: 'a', updateId: 'a');
      await tester.pumpAndSettle();
      expect(shown(tester), 'Alpha');
    });

    testWidgets('an edited preset shows [X] [Save] and the menu, in order', (
      tester,
    ) async {
      await pump(tester, selectedId: 'a', updateId: 'a');
      expect(_key('Discard'), findsNothing);
      expect(_key('Update'), findsNothing);
      await pump(tester, updateId: 'a', withDiscard: false);
      await tester.pumpAndSettle();
      expect(_key('Discard'), findsNothing);
      expect(_key('Update'), findsOneWidget);
      // No origin: nothing to go back to or save over.
      await pump(tester);
      await tester.pumpAndSettle();
      expect(_key('Discard'), findsNothing);
      expect(_key('Update'), findsNothing);

      await pump(tester, updateId: 'a');
      await tester.pumpAndSettle();
      expect(find.widgetWithIcon(IconButton, Icons.close), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);
      final x = tester.getCenter(_key('Discard')).dx;
      final save = tester.getCenter(_key('Update')).dx;
      final more = tester.getCenter(_key('Actions')).dx;
      expect(x, lessThan(save));
      expect(save, lessThan(more));
    });

    testWidgets('Discard asks "Discard changes?" first', (tester) async {
      await pump(tester, updateId: 'a');
      await tester.tap(_key('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      expect(find.text('Back to "Alpha"?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);

      await tester.tap(_key('Discard'));
      await tester.pumpAndSettle();
      await tester.tap(_key('DiscardConfirm'));
      await tester.pumpAndSettle();
      expect(calls, ['discard a']);
    });

    testWidgets('Save overwrites the origin preset', (tester) async {
      await pump(tester, updateId: 'a', manageId: 'a');
      await tester.tap(_key('Update'));
      await tester.pumpAndSettle();
      expect(calls, ['update a']);
    });

    testWidgets('the buttons fit at 360 px and twice the text size', (
      tester,
    ) async {
      await pump(tester, updateId: 'a', width: 360, textScale: 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_key('Discard'), findsOneWidget);
      expect(_key('Update'), findsOneWidget);
    });

    for (final (width, scale) in <(double, double)>[(320, 2), (280, 2)]) {
      testWidgets('Save shrinks to an icon so the menu keeps its width at '
          '${width.toInt()} px, text x${scale.toInt()}', (tester) async {
        await pump(tester, updateId: 'a', width: width, textScale: scale);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
        final save = _key('Update');
        expect(save, findsOneWidget);
        expect(
          find.descendant(of: save, matching: find.byIcon(Icons.check)),
          findsOneWidget,
        );
        expect(tester.getSize(_key('Dropdown')).width, greaterThan(100));
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(calls, ['update a']);
      });
    }

    testWidgets('Save keeps its label where it fits', (tester) async {
      await pump(tester, updateId: 'a', width: 360);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);
    });

    testWidgets('Discard is hidden when the origin is unavailable', (
      tester,
    ) async {
      // Beta is disabled (unsupported here), so it cannot be re-applied.
      await pump(tester, updateId: 'b');
      await tester.pumpAndSettle();
      expect(shown(tester), 'Beta*');
      expect(_key('Discard'), findsNothing);
    });

    testWidgets(
      'a long name wraps instead of being cut off at twice the text size',
      (tester) async {
        const long = PresetPickerEntry(
          id: 'long',
          label: 'RP150 Green Teal Night Variant With A Long Name',
        );
        const short = PresetPickerEntry(id: 'short', label: 'Short');
        double height(WidgetTester tester) =>
            tester.getSize(_key('Dropdown')).height;
        await pump(
          tester,
          selectedId: 'short',
          entries: [short],
          width: 800,
          textScale: 2,
        );
        await tester.pumpAndSettle();
        final one = height(tester);
        await pump(
          tester,
          selectedId: 'long',
          entries: [long],
          width: 800,
          textScale: 2,
        );
        await tester.pumpAndSettle();
        expect(shown(tester), long.label);
        expect(height(tester), greaterThan(one));
      },
    );
  });

  group('menu pill', () {
    for (final width in <double>[360, 800]) {
      testWidgets('the menu and its rows span the pill at $width px', (
        tester,
      ) async {
        await pump(tester, selectedId: 'a', width: width);
        await tester.tap(_key('Dropdown'));
        await tester.pumpAndSettle();
        final pill = tester.getRect(_key('Dropdown'));
        final row = tester.getRect(
          find.widgetWithText(MenuItemButton, 'Alpha'),
        );
        expect(row.width, closeTo(pill.width, 1));
        expect(row.left, closeTo(pill.left, 1));
      });
    }

    testWidgets('lists Custom only while nothing is selected', (tester) async {
      await pump(tester);
      expect(shown(tester), 'Custom');
      await tester.tap(_key('Dropdown'));
      await tester.pumpAndSettle();
      expect(find.text('Custom'), findsWidgets);
      expect(find.text('Normal'), findsOneWidget);
    });

    testWidgets('checks the current choice and drops Custom', (tester) async {
      await pump(tester, selectedId: 'a');
      expect(shown(tester), 'Alpha');
      await tester.tap(_key('Dropdown'));
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNWidgets(3));
      expect(find.text('Custom'), findsNothing);
      // The current choice carries the check.
      expect(
        find.descendant(
          of: find.widgetWithText(MenuItemButton, 'Alpha'),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
    });

    testWidgets('is a menu pill, never a dropdown field', (tester) async {
      await pump(tester, selectedId: 'a');
      expect(find.byType(DropdownMenu<String>), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(shown(tester), 'Alpha');
    });

    testWidgets('reads as one button with its label and value', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, selectedId: 'a');
      expect(
        tester.getSemantics(find.bySemanticsLabel('Preset: Alpha')),
        matchesSemantics(
          label: 'Preset: Alpha',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('selecting another entry reports it, the same one does not', (
      tester,
    ) async {
      await pump(tester, selectedId: 'a');
      await tester.tap(_key('Dropdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alpha').last);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);

      await tester.tap(_key('Dropdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Normal').last);
      await tester.pumpAndSettle();
      expect(calls, ['select none']);
    });

    testWidgets('a disabled entry explains itself and cannot be chosen', (
      tester,
    ) async {
      await pump(tester, selectedId: 'a');
      await tester.tap(_key('Dropdown'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MenuItemButton>(find.widgetWithText(MenuItemButton, 'Beta'))
            .onPressed,
        isNull,
      );
      expect(find.byTooltip('Not available here'), findsOneWidget);
      expect(
        tester
            .widget<MenuItemButton>(
              find.widgetWithText(MenuItemButton, 'Alpha'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('Beta'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
    });

    testWidgets('disabling the picker dims it, keeps it readable and closed', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, selectedId: 'a', enabled: false);
      // While casting the pill stays legible at half strength.
      expect(
        tester
            .widget<Opacity>(
              find
                  .descendant(
                    of: _key('Dropdown'),
                    matching: find.byType(Opacity),
                  )
                  .first,
            )
            .opacity,
        0.5,
      );
      expect(shown(tester), 'Alpha');
      expect(
        tester.getSemantics(find.bySemanticsLabel('Preset: Alpha')),
        matchesSemantics(
          label: 'Preset: Alpha',
          isButton: true,
          hasEnabledState: true,
        ),
      );
      await tester.tap(_key('Dropdown'));
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNothing);
      expect(tester.widget<IconButton>(_key('Actions')).onPressed, isNull);
      handle.dispose();
    });
  });

  group('actions menu', () {
    testWidgets('offers only Save as new without a target', (tester) async {
      await pump(tester);
      await openMenu(tester);
      expect(_key('SaveNew'), findsOneWidget);
      expect(_key('Update'), findsNothing);
      expect(_key('Rename'), findsNothing);
      expect(_key('Delete'), findsNothing);
    });

    testWidgets('names the preset each action targets', (tester) async {
      await pump(tester, selectedId: 'none', updateId: 'a', manageId: 'a');
      await openMenu(tester);
      expect(find.text('Save as new…'), findsOneWidget);
      expect(find.text('Rename "Alpha"…'), findsOneWidget);
      expect(find.text('Delete "Alpha"'), findsOneWidget);
      // Save and Discard live on the row, not in the menu.
      expect(find.widgetWithText(MenuItemButton, 'Save'), findsNothing);
    });
  });

  group('names', () {
    testWidgets('Save as new reports the typed name and closes', (
      tester,
    ) async {
      await pump(tester);
      await menuAction(tester, 'SaveNew');
      await tester.enterText(_key('NameInput'), 'Brisk');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(calls, ['save Brisk']);
      expect(_key('NameInput'), findsNothing);
    });

    testWidgets('a refused name stays open with the error inline', (
      tester,
    ) async {
      saveError = 'Name already used';
      await pump(tester);
      await menuAction(tester, 'SaveNew');
      await tester.enterText(_key('NameInput'), 'Alpha');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Name already used'), findsOneWidget);
      expect(_key('NameInput'), findsOneWidget);

      saveError = null;
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(calls, ['save Alpha', 'save Alpha']);
      expect(_key('NameInput'), findsNothing);
    });

    testWidgets('Cancel closes without saving', (tester) async {
      await pump(tester);
      await menuAction(tester, 'SaveNew');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(_key('NameInput'), findsNothing);
    });

    testWidgets('Rename starts from the current name', (tester) async {
      await pump(tester, selectedId: 'a', manageId: 'a');
      await menuAction(tester, 'Rename');
      expect(find.text('Rename preset'), findsOneWidget);
      expect(
        tester.widget<TextField>(_key('NameInput')).controller!.text,
        'Alpha',
      );
      await tester.enterText(_key('NameInput'), 'Omega');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(calls, ['rename a Omega']);
    });

    testWidgets('a refused rename shows its error', (tester) async {
      saveError = 'Too long';
      await pump(tester, selectedId: 'a', manageId: 'a');
      await menuAction(tester, 'Rename');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Too long'), findsOneWidget);
    });
  });

  group('delete', () {
    testWidgets('asks first, then deletes the target', (tester) async {
      await pump(tester, selectedId: 'a', manageId: 'a');
      await menuAction(tester, 'Delete');
      expect(find.text('Delete "Alpha"?'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(_key('DeleteConfirm'));
      await tester.pumpAndSettle();
      expect(calls, ['delete a']);
    });

    testWidgets('cancelling keeps the preset', (tester) async {
      await pump(tester, selectedId: 'a', manageId: 'a');
      await menuAction(tester, 'Delete');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Delete "Alpha"?'), findsNothing);
    });
  });
}
