import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_menu_picker.dart';

final _options = <NavisMenuOption<int>>[
  for (var i = 0; i < 30; i++)
    NavisMenuOption(value: i, label: 'Choice number $i'),
];

Widget _app({
  required ValueChanged<int> onSelected,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
  Brightness brightness = Brightness.dark,
  bool enabled = true,
  bool expand = false,
  NavisMenuPickerStyle style = NavisMenuPickerStyle.pill,
}) => MaterialApp(
  theme: ThemeData(
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFFE8825F),
      brightness: brightness,
    ),
  ),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: Directionality(textDirection: direction, child: child!),
  ),
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Align(
        alignment: Alignment.topCenter,
        child: NavisMenuPicker<int>(
          key: const ValueKey('picker'),
          label: 'Sort',
          value: 2,
          options: _options,
          onSelected: onSelected,
          enabled: enabled,
          expand: expand,
          style: style,
        ),
      ),
    ),
  ),
);

void main() {
  for (final width in <double>[390, 412, 800, 1280, 1920]) {
    testWidgets('$width px: opens, scrolls under 320 dp and applies', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final picked = <int>[];
      await tester.pumpWidget(_app(onSelected: picked.add));
      await tester.tap(find.byKey(const ValueKey('picker')));
      await tester.pumpAndSettle();
      final panel = find.ancestor(
        of: find.byType(MenuItemButton).first,
        matching: find.byType(SingleChildScrollView),
      );
      expect(tester.getSize(panel.first).height, lessThanOrEqualTo(320));
      await tester.tap(find.widgetWithText(MenuItemButton, 'Choice number 0'));
      await tester.pumpAndSettle();
      expect(picked, [0]);
      expect(find.byType(MenuItemButton), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      testWidgets('${brightness.name} ${direction.name} at 200 percent text', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _app(
            onSelected: (_) {},
            textScale: 2,
            direction: direction,
            brightness: brightness,
            expand: true,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('picker')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('the field style is 56 dp tall and fills the width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(onSelected: (_) {}, style: NavisMenuPickerStyle.field),
    );
    final size = tester.getSize(find.byKey(const ValueKey('picker')));
    expect(size.height, 56);
    expect(size.width, 390 - 32);
  });

  testWidgets('disabled is half strength and does not open', (tester) async {
    final picked = <int>[];
    await tester.pumpWidget(_app(onSelected: picked.add, enabled: false));
    expect(
      tester
          .widget<Opacity>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('picker')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity,
      0.5,
    );
    await tester.tap(find.byKey(const ValueKey('picker')));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(picked, isEmpty);
  });
}
