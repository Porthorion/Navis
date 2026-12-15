import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';

void main() {
  Future<List<String>> pumpRow(
    WidgetTester tester, {
    Size size = const Size(390, 800),
    bool desktop = false,
    String current = 'b',
  }) async {
    setAdaptiveTestViewport(tester, size);
    final picks = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SettingsChoiceRow<String>(
                searchItem: null,
                title: 'Style',
                description: 'Pick one.',
                current: current,
                choices: const <SettingsChoice<String>>[
                  SettingsChoice<String>('a', 'Alpha'),
                  SettingsChoice<String>('b', 'Beta', subtitle: 'Current'),
                  SettingsChoice<String>('c', 'Gamma', enabled: false),
                ],
                onChanged: picks.add,
              ),
            ),
          ),
        ),
      ),
    );
    return picks;
  }

  testWidgets('shows the current label and picking another saves it', (
    tester,
  ) async {
    final picks = await pumpRow(tester);
    expect(find.text('Beta'), findsOneWidget);
    await tester.tap(find.text('Style'));
    await tester.pumpAndSettle();
    expect(find.text('Pick one.'), findsOneWidget);
    expect(find.byType(RadioListTile<String>), findsNWidgets(3));
    await tester.tap(find.byKey(const ValueKey<String>('settings-choice-a')));
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<String>), findsNothing);
    expect(picks, <String>['a']);
  });

  testWidgets('tapping the current choice only closes the sheet', (
    tester,
  ) async {
    final picks = await pumpRow(tester);
    await tester.tap(find.text('Style'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('settings-choice-b')));
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<String>), findsNothing);
    expect(picks, isEmpty);
  });

  testWidgets('a disabled choice cannot be picked', (tester) async {
    final picks = await pumpRow(tester);
    await tester.tap(find.text('Style'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('settings-choice-c')));
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<String>), findsNWidgets(3));
    expect(picks, isEmpty);
  });

  testWidgets('a hint moves the label to the trailing edge', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 800));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsChoiceRow<int>(
            searchItem: null,
            title: 'Style',
            subtitle: 'A hint.',
            current: 1,
            choices: const <SettingsChoice<int>>[SettingsChoice<int>(1, 'One')],
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('A hint.'), findsOneWidget);
    expect(find.text('One'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('One')).dx,
      greaterThan(tester.getTopLeft(find.text('A hint.')).dx),
    );
  });

  testWidgets('at 2.0 text a hint row puts the label under the hint', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(360, 800));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SettingsChoiceRow<int>(
            searchItem: null,
            title: 'Style',
            subtitle: 'A hint that is long enough to wrap.',
            current: 1,
            choices: const <SettingsChoice<int>>[
              SettingsChoice<int>(1, 'A long current label'),
            ],
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('A long current label')).dy,
      greaterThan(
        tester.getBottomLeft(find.textContaining('A hint that is')).dy - 1,
      ),
    );
  });

  testWidgets('a current value outside the choices shows itself', (
    tester,
  ) async {
    await pumpRow(tester, current: 'zzz');
    expect(find.text('zzz'), findsOneWidget);
  });

  testWidgets('on desktop the choices open as a popover next to the row', (
    tester,
  ) async {
    final picks = await pumpRow(
      tester,
      size: const Size(1280, 900),
      desktop: true,
    );
    final row = tester.getRect(find.byType(SettingsChoiceRow<String>));
    await tester.tap(find.text('Style'));
    await tester.pumpAndSettle();
    final first = tester.getRect(find.byType(RadioListTile<String>).first);
    expect(first.top, greaterThan(row.top), reason: 'not a bottom sheet');
    expect(first.bottom, lessThan(900));
    await tester.tap(find.byKey(const ValueKey<String>('settings-choice-a')));
    await tester.pumpAndSettle();
    expect(picks, <String>['a']);
  });

  testWidgets('Settings search lands on the row for one of its options', (
    tester,
  ) async {
    Future<void> pumpFor(String opt) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsFocusScope(
            focus: SettingsSearchItem.replayGain,
            opt: opt,
            child: SettingsChoiceRow<String>(
              searchItem: SettingsSearchItem.replayGain,
              title: 'Style',
              current: 'a',
              choices: const <SettingsChoice<String>>[
                SettingsChoice<String>('a', 'Alpha'),
                SettingsChoice<String>('b', 'Beta'),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await pumpFor('Beta');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // The row says what to pick; the sheet is never opened for the user.
    expect(find.text('Tap to choose Beta'), findsOneWidget);
    expect(find.byType(RadioListTile<String>), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
    await pumpFor('Nope');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Tap to choose'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });
}
