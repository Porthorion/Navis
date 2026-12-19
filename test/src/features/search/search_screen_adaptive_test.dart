import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../helpers/adaptive_test_harness.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/offline_glyph_harness.dart';

ProviderContainer _createContainerWithDatabase({
  List<Override> overrides = const <Override>[],
}) {
  final database = createTestDatabase();
  final container = ProviderContainer(
    overrides: withTestDatabase(database, overrides: overrides),
  );
  addTearDown(() async {
    container.dispose();
    await database.close();
  });
  return container;
}

Future<void> _pumpSearchScreen(
  WidgetTester tester,
  ProviderContainer container, {
  bool desktopIconsOnly = false,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) => OfflineGlyphScopeHost(child: child!),
        home: DesktopNavigationPresentationScope(
          iconsOnly: desktopIconsOnly,
          child: const SearchScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, size, title) in <(String, Size, Finder?)>[
    ('phone', const Size(390, 844), find.text('Search')),
    ('tablet', const Size(700, 1000), null),
    ('compact wide', const Size(900, 420), null),
  ])
    testWidgets('offline glyph never moves the Search header ($name)', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      setAdaptiveTestViewport(tester, size);
      await _pumpSearchScreen(
        tester,
        _createContainerWithDatabase(overrides: offlineGlyphOverrides),
      );
      await expectOfflineGlyphMovesNothing(
        tester,
        title: title ?? find.byType(TextField),
        action: title == null ? null : find.byType(TextField),
      );
    });

  testWidgets(
    'search screen follows shared adaptive context width matrix on desktop runtime',
    (tester) async {
      if (!sqliteAvailable) {
        return;
      }
      setAdaptiveTestViewport(tester, const Size(599, 1000));
      final container = _createContainerWithDatabase();
      await _pumpSearchScreen(tester, container);

      expect(find.byType(DesktopFrame), findsNothing);
      // The phone layout has no app bar: the title is on the page and the
      // field sits at the bottom.
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('Search'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final transitions = <({Size size, bool desktopFrame, bool appBar})>[
        (size: const Size(700, 1000), desktopFrame: false, appBar: false),
        (size: const Size(840, 1000), desktopFrame: false, appBar: false),
        (size: const Size(1200, 1000), desktopFrame: true, appBar: false),
        (size: const Size(900, 420), desktopFrame: false, appBar: false),
      ];

      for (final step in transitions) {
        tester.view.physicalSize = step.size;
        await tester.pumpAndSettle();
        expect(
          find.byType(DesktopFrame),
          step.desktopFrame ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(AppBar),
          step.appBar ? findsOneWidget : findsNothing,
        );
        if (step.desktopFrame) {
          expect(find.byType(TextField), findsOneWidget);
          expect(
            find.byKey(const ValueKey<String>('desktopSearchWorkspaceTitle')),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  InputDecoration decorationOf(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).decoration!;

  testWidgets('phone field uses the control radius and 14 vertical padding', (
    tester,
  ) async {
    if (!sqliteAvailable) return;
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await _pumpSearchScreen(tester, _createContainerWithDatabase());
    final shape = NavisShapeData.of(tester.element(find.byType(TextField)));
    final border = decorationOf(tester).border! as OutlineInputBorder;
    expect(border.borderRadius, shape.controlAll);
    expect((decorationOf(tester).contentPadding! as EdgeInsets).vertical, 28);
  });

  testWidgets('desktop field keeps the md radius', (tester) async {
    if (!sqliteAvailable) return;
    setAdaptiveTestViewport(tester, const Size(1200, 1000));
    await _pumpSearchScreen(tester, _createContainerWithDatabase());
    final shape = NavisShapeData.of(tester.element(find.byType(TextField)));
    final border = decorationOf(tester).border! as OutlineInputBorder;
    expect(border.borderRadius, shape.mdAll);
  });

  testWidgets('320x568 at text scale 2.0: the field does not overflow', (
    tester,
  ) async {
    if (!sqliteAvailable) return;
    setAdaptiveTestViewport(tester, const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpSearchScreen(tester, _createContainerWithDatabase());
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
