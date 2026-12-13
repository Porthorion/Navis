import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

/// A [PerformanceModeController] with a fixed state that records writes.
class _FakePerformanceMode extends PerformanceModeController {
  new(this.initial);

  final PerformanceModeState initial;
  final List<PerformanceModePreference> writes = <PerformanceModePreference>[];

  @override
  PerformanceModeState build() => initial;

  @override
  Future<void> setPreference(PerformanceModePreference preference) async {
    writes.add(preference);
    state = PerformanceModeState(
      preference: preference,
      tier: initial.tier,
      thermalHot: initial.thermalHot,
      powerSave: initial.powerSave,
    );
  }
}

final _l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  final database = createTestDatabase();
  tearDownAll(database.close);

  Future<_FakePerformanceMode> pump(
    WidgetTester tester,
    PerformanceModeState state, {
    AppearancePage? page,
    bool desktop = false,
    Size size = const Size(390, 844),
    TextScaler textScaler = TextScaler.noScaling,
    SettingsSearchItem? focus,
  }) async {
    setAdaptiveTestViewport(tester, size);
    final fake = _FakePerformanceMode(state);
    final overrides = <Override>[
      ...withTestDatabase(
        database,
        overrides: <Override>[
          pendingSetupHighlightsProvider.overrideWithValue(
            const <SetupHighlight>{},
          ),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          performanceModeProvider.overrideWith(() => fake),
        ],
      ),
    ];
    Widget home = AppearanceSettingsScreen(page: page, focus: focus);
    if (desktop) {
      home = AdaptiveContextScope(
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: size,
          safePadding: EdgeInsets.zero,
        ),
        child: home,
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fake;
  }

  final status = find.textContaining('On now');
  final fullEffects = find.text('Full effects on this device');

  testWidgets('segments write the chosen preference', (tester) async {
    final fake = await pump(tester, const PerformanceModeState());
    expect(find.text('Performance Mode'), findsOneWidget);
    expect(find.text(_l10n.performanceModeDescription), findsOneWidget);
    expect(find.byType(SegmentedButton<PerformanceModePreference>), findsOne);
    expect(find.byType(NavisSwitchListTile), findsNothing);
    await tester.tap(find.text('On'));
    await tester.pump();
    await tester.tap(find.text('Off'));
    await tester.pump();
    await tester.tap(find.text('Auto'));
    await tester.pump();
    expect(fake.writes, <PerformanceModePreference>[
      PerformanceModePreference.on,
      PerformanceModePreference.off,
      PerformanceModePreference.auto,
    ]);
  });

  testWidgets('Auto names why it is on, or says full effects', (tester) async {
    final cases = <(PerformanceModeState, String)>[
      (
        const PerformanceModeState(tier: DeviceTier.weak),
        'On now: weak device',
      ),
      (const PerformanceModeState(thermalHot: true), 'On now: device is warm'),
      (const PerformanceModeState(powerSave: true), 'On now: battery saver'),
    ];
    for (final (state, text) in cases) {
      await pump(tester, state);
      expect(find.text(text), findsOneWidget, reason: text);
      expect(fullEffects, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
    await pump(tester, const PerformanceModeState());
    expect(fullEffects, findsOneWidget);
    expect(status, findsNothing);
  });

  testWidgets('no status line for On or Off', (tester) async {
    for (final preference in <PerformanceModePreference>[
      PerformanceModePreference.on,
      PerformanceModePreference.off,
    ]) {
      await pump(
        tester,
        PerformanceModeState(
          preference: preference,
          tier: DeviceTier.weak,
          powerSave: true,
        ),
      );
      expect(status, findsNothing);
      expect(fullEffects, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('desktop has an On/Off switch and no Auto', (tester) async {
    final fake = await pump(
      tester,
      const PerformanceModeState(),
      desktop: true,
      size: const Size(1280, 800),
    );
    expect(
      find.byType(SegmentedButton<PerformanceModePreference>),
      findsNothing,
    );
    expect(find.text('Auto'), findsNothing);
    expect(status, findsNothing);
    expect(fullEffects, findsNothing);
    final tile = find.ancestor(
      of: find.text('Performance Mode'),
      matching: find.byType(NavisSwitchListTile),
    );
    expect(tester.widget<NavisSwitchListTile>(tile).value, isFalse);
    await tester.tap(find.byType(NavisSwitchListTile));
    await tester.pump();
    expect(fake.writes, <PerformanceModePreference>[
      PerformanceModePreference.on,
    ]);
    expect(tester.widget<NavisSwitchListTile>(tile).value, isTrue);
    await tester.tap(find.byType(NavisSwitchListTile));
    await tester.pump();
    expect(fake.writes.last, PerformanceModePreference.off);
  });

  testWidgets('320 dp at text scale 2 does not overflow', (tester) async {
    await pump(
      tester,
      const PerformanceModeState(tier: DeviceTier.weak),
      size: const Size(320, 800),
      textScaler: const TextScaler.linear(2),
    );
    await tester.scrollUntilVisible(
      find.text('On now: weak device'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Auto'), findsOneWidget);
  });

  group('Dynamic Album Color row', () {
    final note = find.text('Off while Performance Mode is on');

    testWidgets('says it is off only while Performance Mode is active', (
      tester,
    ) async {
      const tall = Size(800, 4000);
      await pump(
        tester,
        const PerformanceModeState(),
        page: AppearancePage.colors,
        size: tall,
      );
      expect(find.text(_l10n.appearanceDynamicAlbumColorSub), findsOneWidget);
      expect(note, findsNothing);
      await tester.pumpWidget(const SizedBox());
      final fake = await pump(
        tester,
        const PerformanceModeState(preference: PerformanceModePreference.on),
        page: AppearancePage.colors,
        size: tall,
      );
      expect(note, findsOneWidget);
      expect(find.text(_l10n.appearanceDynamicAlbumColorSub), findsNothing);
      expect(fake.writes, isEmpty);
    });
  });

  testWidgets('Settings search finds Performance Mode in Appearance', (
    tester,
  ) async {
    final entries = settingsSearchEntries(<SettingsSearchEntry>[
      SettingsSearchEntry(
        title: _l10n.settingsAppearanceTitle,
        icon: Icons.circle,
        page: SettingsPage.appearance,
      ),
    ], _l10n);
    for (final query in <String>['performance mode', 'battery saver']) {
      final hit = searchSettings(query, entries).first;
      expect(hit.entry.item, SettingsSearchItem.performanceMode, reason: query);
    }
    expect(SettingsSearchItem.performanceMode.location, '/settings/appearance');
  });

  testWidgets('a search result scrolls to and lights the row', (tester) async {
    await pump(
      tester,
      const PerformanceModeState(),
      focus: SettingsSearchItem.performanceMode,
    );
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is SettingsSearchTarget &&
            w.item == SettingsSearchItem.performanceMode,
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
  });
}
