import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/auto/domain/android_auto_layout.dart';
import 'package:navis/src/features/settings/presentation/android_auto_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

import '../../../../helpers/test_database.dart';

void main() {
  late NavisDatabase database;

  Future<void> pump(
    WidgetTester tester, {
    double textScale = 1,
    Widget home = const AndroidAutoSettingsScreen(),
  }) async {
    tester.view.physicalSize = const Size(400, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    database = createTestDatabase();
    await tester.runAsync(database.appSettingsDao.getSettings);
    final container = ProviderContainer(overrides: withTestDatabase(database));
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<AndroidAutoLayout> stored(WidgetTester tester) async {
    final row = await tester.runAsync(database.appSettingsDao.getSettings);
    return AndroidAutoLayout.decode(row!.androidAutoLayout);
  }

  Finder tab(String id) => find.byKey(ValueKey<String>('android-auto-tab-$id'));
  Finder tabSwitch(String id) =>
      find.descendant(of: tab(id), matching: find.byType(NavisSwitch));
  NavisSwitchListTile rowTile(WidgetTester tester, String id) => tester.widget(
    find.ancestor(
      of: find.byKey(ValueKey<String>('android-auto-row-$id')),
      matching: find.byType(NavisSwitchListTile),
    ),
  );

  Future<void> tapRow(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(ValueKey<String>('android-auto-row-$id')));
    await tester.pumpAndSettle();
  }

  Future<void> tapTab(WidgetTester tester, String id) async {
    await tester.tap(tabSwitch(id));
    await tester.pumpAndSettle();
  }

  testWidgets('reorders the tabs', (tester) async {
    await pump(tester);
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(3, 0);
    await tester.pumpAndSettle();
    expect((await stored(tester)).tabs.first, AutoMediaRoot.library);
    expect(
      tester.getTopLeft(tab(AutoMediaRoot.library)).dy,
      lessThan(tester.getTopLeft(tab(AutoMediaRoot.liked)).dy),
    );
  });

  testWidgets('a hidden tab disables its rows and keeps their values', (
    tester,
  ) async {
    await pump(tester);
    await tapRow(tester, AutoMediaRoot.instantMix);
    await tapTab(tester, AutoMediaRoot.liked);
    final layout = await stored(tester);
    expect(layout.hidden, {AutoMediaRoot.instantMix, AutoMediaRoot.liked});
    expect(rowTile(tester, AutoMediaRoot.instantMix).value, isFalse);
    expect(rowTile(tester, AutoMediaRoot.instantMix).onChanged, isNull);
    expect(rowTile(tester, AutoMediaRoot.likedSongs).value, isTrue);
    expect(rowTile(tester, AutoMediaRoot.likedSongs).onChanged, isNull);
  });

  testWidgets('the last tab and the last row are locked with a reason', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Keep at least one tab on'), findsNothing);
    await tapRow(tester, AutoMediaRoot.resumeQueue);
    expect(rowTile(tester, AndroidAutoLayout.recentlyPlayed).onChanged, isNull);
    expect(find.text('Keep at least one row on'), findsOneWidget);
    for (final id in AndroidAutoLayout.defaultTabs.skip(1)) {
      await tapTab(tester, id);
    }
    expect(
      tester.widget<NavisSwitch>(tabSwitch(AutoMediaRoot.liked)).onChanged,
      isNull,
    );
    expect(find.text('Keep at least one tab on'), findsOneWidget);
  });

  testWidgets('quick changes before a write lands all survive', (tester) async {
    await pump(tester);
    final hideMix = rowTile(tester, AutoMediaRoot.instantMix).onChanged!;
    final hideRadio = rowTile(tester, AutoMediaRoot.instantRadio).onChanged!;
    final reorder = tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!;
    // No await or pump between them: each starts before the others are stored.
    hideMix(false);
    hideRadio(false);
    reorder(3, 0);
    await tester.pumpAndSettle();
    final layout = await stored(tester);
    expect(layout.hidden, {
      AutoMediaRoot.instantMix,
      AutoMediaRoot.instantRadio,
    });
    expect(layout.tabs.first, AutoMediaRoot.library);
  });

  testWidgets('keeps its back arrow when pushed in the two-pane layout', (
    tester,
  ) async {
    await pump(tester, home: const Scaffold());
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) => const SettingsPaneScope(
              pageColumn: 400,
              previewColumn: 0,
              child: AndroidAutoSettingsScreen(),
            ),
          ),
        );
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('lays out at 2.0x text on a phone', (tester) async {
    await pump(tester, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(tab(AutoMediaRoot.library), findsOneWidget);
  });
}
