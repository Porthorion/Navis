import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_section_count_provider.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/album_title_shade.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/night_schedule.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_controller.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/corner_style_provider.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

/// The pages Appearance is split into (Colors, Layout, Shape), plus Interface
/// and Desktop settings. The Appearance pages hold everything a Look saves;
/// Interface and Desktop hold no Look field.
enum _Page {
  colors,
  layout,
  shape,
  interface,
  desktop;

  bool get onAppearance => index <= shape.index;
}

/// One control on the Appearance or Interface page, driven through the real
/// screen.
///
/// [fields] are the Look fields the control changes (empty for settings a
/// Look does not hold) and [columns] the settings columns it writes. Both are
/// compared with what actually changed, so a control that writes a second
/// field, the wrong field or nothing fails its row. [writers] name the DAO
/// writes the control uses; the guard test below fails when the screen gains
/// a writer no row lists.
class _Control {
  const new(
    this.name, {
    required this.writers,
    required this.columns,
    required this.act,
    required this.effect,
    required this.search,
    this.fields = const <String>{},
    this.seed,
    this.desktop = false,
    this.page = _Page.colors,
  });

  final String name;
  final Set<String> writers;
  final Set<String> columns;
  final Set<String> fields;
  final bool desktop;

  final _Page page;

  /// The Settings search result that opens this control's page; null only on
  /// Shape, which has no row targets yet.
  final SettingsSearchItem? search;

  /// Settings in place before the Look is saved, so the control has something
  /// to change.
  final Future<void> Function(NavisDatabase db)? seed;
  final Future<void> Function(WidgetTester tester) act;

  /// The app-level state the rest of the app reads.
  final void Function(ProviderContainer container) effect;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final l10n = lookupAppLocalizations(const Locale('en'));
  late NavisDatabase database;
  late ProviderContainer container;

  setUpAll(() async {
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([inter.load(), icons.load()]);
  });

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });

  // ── harness ──────────────────────────────────────────────────────────────

  Widget app({required bool desktop, required _Page page}) {
    final screen = switch (page) {
      _Page.colors => const AppearanceSettingsScreen(
        page: AppearancePage.colors,
      ),
      _Page.layout => const AppearanceSettingsScreen(
        page: AppearancePage.layout,
      ),
      _Page.shape => const AppearanceSettingsScreen(page: AppearancePage.shape),
      _Page.interface => const InterfaceSettingsScreen(),
      _Page.desktop => const DesktopSettingsScreen(),
    };
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // 24-hour so the time picker's input mode takes plain numbers.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
        theme: buildDarkTheme(
          resolveColorSchemeSeedColor(null),
          style: NavisColorStyle.pastel,
        ),
        home: desktop
            ? AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: true,
                  viewportSize: const Size(1280, 7000),
                  safePadding: EdgeInsets.zero,
                ),
                child: screen,
              )
            : screen,
      ),
    );
  }

  /// Drift's re-query lives in the fake-async zone, so each real write gets a
  /// turn there. Bounded pumps: the page has an endlessly blinking icon, so
  /// it never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  /// Opens Interface's collapsed Home sections disclosure.
  Future<void> openHomeSections(WidgetTester tester) =>
      tap(tester, find.text(l10n.interfaceHomeSectionsGroupTitle));

  Future<void> pumpPage(
    WidgetTester tester, {
    required Future<void> Function(NavisDatabase db)? seed,
    required bool desktop,
    required _Page page,
  }) async {
    // Tall enough that every control is built without scrolling.
    setAdaptiveTestViewport(
      tester,
      desktop ? const Size(1280, 7000) : const Size(390, 7000),
    );
    database = createTestDatabase();
    await tester.runAsync(() async {
      await database.appSettingsDao.getSettings();
      await database.appSettingsDao.updateColorStyle('pastel');
      await database.appSettingsDao.updateThemeMode('dark');
      await seed?.call(database);
    });
    container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          // The Page Visibility stage's counts read playlists and a token.
          librarySectionCountProvider.overrideWith((ref, section) => null),
          desktopWindowControllerProvider.overrideWith(
            (ref) => DesktopWindowController.fallback(desktopRuntime: true),
          ),
          pendingSetupHighlightsProvider.overrideWithValue(
            const <SetupHighlight>{},
          ),
          nowProvider.overrideWithValue(() => DateTime(2026, 10, 10, 23)),
          setupHighlightsServiceProvider.overrideWith(
            (ref) =>
                SetupHighlightsService(() async {}, () async {}, (_) async {}),
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(app(desktop: desktop, page: page));
    await settle(tester);
  }

  /// Leaves the page and comes back to [page] with the same container.
  Future<void> reenter(
    WidgetTester tester, {
    required bool desktop,
    required _Page page,
  }) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(desktop: desktop, page: page));
    await settle(tester);
  }

  /// Scheduled Auto keeps a boundary timer in the container, and the test
  /// framework checks for pending timers before the tear-downs run.
  Future<void> releasePage(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }

  Future<Map<String, Object?>> row(WidgetTester tester) async =>
      Map<String, Object?>.from(
        (await tester.runAsync(database.appSettingsDao.getSettings))!.toJson(),
      );

  Set<String> changed(
    Map<String, Object?> before,
    Map<String, Object?> after,
  ) => {
    for (final key in {...before.keys, ...after.keys})
      if (key != 'updatedAt' && before[key] != after[key]) key,
  };

  AppSettingsModel settings() =>
      container.read(appSettingsProvider).requireValue;
  Map<String, Object?> snapshot() =>
      AppearanceSnapshot.capture(settings()).toJson();
  AppearanceLooksState looks() =>
      container.read(appearanceLooksControllerProvider);

  /// The selected Look chip's text, else Custom.
  String pickerText(WidgetTester tester) =>
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .where((chip) => chip.selected)
          .map((chip) => ((chip.label as Semantics).child! as Text).data!)
          .firstOrNull ??
      'Custom';

  Future<void> saveBaseLook(WidgetTester tester) async {
    var done = false;
    final saving = container
        .read(appearanceLooksControllerProvider.notifier)
        .saveAsNew('Base')
        .whenComplete(() => done = true);
    for (var i = 0; i < 20 && !done; i++) {
      await settle(tester);
    }
    await saving;
    await settle(tester);
  }

  // ── finders ──────────────────────────────────────────────────────────────

  Finder within(Key key, String text) =>
      find.descendant(of: find.byKey(key), matching: find.text(text));
  Finder inSelector(String key, String text) =>
      within(ValueKey<String>(key), text);
  Finder shape(String label, String option) => find.descendant(
    of: find
        .ancestor(of: find.text(label), matching: find.byType(Column))
        .first,
    matching: find.text(option),
  );
  Finder artworkSegment(String label) =>
      inSelector('artworkSizeSelector', label);
  Finder themeMode(String label) => find.descendant(
    of: find.byType(ThemeModeSelector),
    matching: find.text(label),
  );
  Finder panelKey(String name) =>
      find.byKey(ValueKey<String>('colorTuning-$name'));

  /// Opens Fine-Tune Colors, runs [steps], and closes the panel again.
  Future<void> withTuningPanel(
    WidgetTester tester,
    Future<void> Function() steps,
  ) async {
    await tap(tester, find.byKey(const ValueKey<String>('colorTuningOption')));
    await steps();
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
  }

  Future<void> pickHex(WidgetTester tester, String hex, String button) async {
    await tap(
      tester,
      find.descendant(
        of: find.byType(ColorSchemeGrid),
        matching: find.byIcon(Icons.add),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, l10n.appearanceColorPickerHexLabel),
      hex,
    );
    await settle(tester);
    await tap(tester, find.text(button));
  }

  Future<void> pickNightTime(
    WidgetTester tester, {
    required bool start,
    required int hour,
    required int minute,
  }) async {
    final chips = find.byType(ActionChip);
    await tap(tester, start ? chips.first : chips.last);
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final fields = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), '$hour');
    await tester.enterText(fields.at(1), '$minute');
    await tap(tester, find.text('OK'));
  }

  int presetValue(int index) => presetColors[index].color.toARGB32();
  Future<void> nightOn(NavisDatabase db) =>
      db.appSettingsDao.updateNightSchedule(
        enabled: true,
        startMinutes: NightSchedule.defaultStartMinutes,
        endMinutes: NightSchedule.defaultEndMinutes,
      );
  Future<void> autoScheduled(NavisDatabase db) async {
    await db.appSettingsDao.updateThemeMode('system');
    await db.appSettingsDao.updateAutoTheme(source: 'schedule');
  }

  const hiddenOnce = '["recently_added"]';

  // ── the table ────────────────────────────────────────────────────────────

  final controls = <_Control>[
    // Theme
    for (final (name, label, value) in <(String, String, String)>[
      ('light', l10n.appearanceThemeLight, 'light'),
      ('oled', l10n.appearanceThemeOled, 'oled'),
      ('system', l10n.appearanceThemeSystem, 'system'),
    ])
      _Control(
        search: SettingsSearchItem.themeMode,
        'Theme mode: $name',
        writers: {'updateThemeMode'},
        columns: {'themeMode'},
        fields: {'themeMode'},
        act: (t) => tap(t, themeMode(label)),
        effect: (c) => expect(c.read(themeModeProvider), value),
      ),
    _Control(
      search: SettingsSearchItem.themeMode,
      'Use OLED when dark (Auto)',
      writers: {'updateOledForAuto'},
      columns: {'oledForAuto'},
      fields: {'oledForAuto'},
      seed: (db) => db.appSettingsDao.updateThemeMode('system'),
      act: (t) => tap(t, find.text(l10n.appearanceOledForAutoLabel)),
      effect: (c) => expect(c.read(oledForAutoProvider), isTrue),
    ),

    // Color
    for (final name in <String>['neutral', 'immersive', 'night'])
      _Control(
        search: SettingsSearchItem.colorScheme,
        'Color style: $name',
        writers: {'updateColorStyle'},
        columns: {'colorStyle'},
        fields: {'colorStyle'},
        act: (t) =>
            tap(t, find.byKey(ValueKey<String>('colorStyleTile-$name'))),
        effect: (c) {
          expect(c.read(colorStyleProvider), NavisColorStyle.parse(name));
          expect(
            c.read(effectiveColorStyleProvider),
            NavisColorStyle.parse(name),
          );
        },
      ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Fine-Tune: Color intensity',
      writers: {'colorTuning'},
      columns: {'colorVividness'},
      fields: {'colorVividness'},
      act: (t) => withTuningPanel(t, () => tap(t, panelKey('color-plus'))),
      effect: (c) {
        expect(c.read(colorTuningProvider).vividness, 1);
        expect(c.read(effectiveColorTuningProvider).vividness, 1);
      },
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Fine-Tune: Brightness (Dark)',
      writers: {'colorTuning'},
      columns: {'surfaceDepthDark'},
      fields: {'surfaceDepthDark'},
      act: (t) => withTuningPanel(t, () => tap(t, panelKey('brightness-plus'))),
      effect: (c) => expect(c.read(colorTuningProvider).darkDepth, -1),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Fine-Tune: Brightness (Light)',
      writers: {'colorTuning'},
      columns: {'surfaceDepthLight'},
      fields: {'surfaceDepthLight'},
      act: (t) => withTuningPanel(t, () async {
        await tap(
          t,
          find.descendant(
            of: panelKey('mode'),
            matching: find.text(l10n.appearanceThemeLight),
          ),
        );
        await tap(t, panelKey('brightness-plus'));
      }),
      effect: (c) => expect(c.read(colorTuningProvider).lightDepth, -1),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Fine-Tune: Tint (Dark)',
      writers: {'colorTuning'},
      columns: {'surfaceTintDark'},
      fields: {'surfaceTintDark'},
      act: (t) => withTuningPanel(t, () => tap(t, panelKey('tint-plus'))),
      effect: (c) => expect(c.read(colorTuningProvider).darkTint, 1),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Fine-Tune: Tint (Light)',
      writers: {'colorTuning'},
      columns: {'surfaceTintLight'},
      fields: {'surfaceTintLight'},
      act: (t) => withTuningPanel(t, () async {
        await tap(
          t,
          find.descendant(
            of: panelKey('mode'),
            matching: find.text(l10n.appearanceThemeLight),
          ),
        );
        await tap(t, panelKey('tint-plus'));
      }),
      effect: (c) => expect(c.read(colorTuningProvider).lightTint, 1),
    ),
    _Control(
      search: SettingsSearchItem.controlColor,
      'Controls: Accent',
      writers: {'colorTuning'},
      columns: {'controlColor'},
      fields: {'controlColor'},
      act: (t) => tap(
        t,
        find.descendant(
          of: find.byKey(const ValueKey<String>('controlColorSelector')),
          matching: find.text(l10n.appearanceColorTuningControlsAccent),
        ),
      ),
      effect: (c) => expect(
        c.read(colorTuningProvider).controls,
        NavisControlColor.accent,
      ),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Fine-Tune: Reset',
      writers: {'colorTuning'},
      columns: {'colorVividness'},
      fields: {'colorVividness'},
      seed: (db) =>
          db.appSettingsDao.updateColorTuning(const ColorTuning(vividness: 2)),
      act: (t) => withTuningPanel(t, () => tap(t, panelKey('reset'))),
      effect: (c) => expect(c.read(colorTuningProvider), ColorTuning.none),
    ),
    _Control(
      search: SettingsSearchItem.themeMode,
      'Auto source: Scheduled',
      writers: {'updateAutoTheme'},
      columns: {'autoThemeSource'},
      seed: (db) => db.appSettingsDao.updateThemeMode('system'),
      act: (t) => tap(t, find.text(l10n.appearanceAutoSourceSchedule)),
      effect: (c) => expect(c.read(autoThemeSourceProvider), 'schedule'),
    ),
    _Control(
      search: SettingsSearchItem.themeMode,
      'Auto dark window: start time',
      writers: {'updateAutoTheme'},
      columns: {'autoDarkStartMinutes'},
      seed: autoScheduled,
      act: (t) => pickNightTime(t, start: true, hour: 21, minute: 15),
      effect: (c) =>
          expect(c.read(autoDarkScheduleProvider).startMinutes, 21 * 60 + 15),
    ),
    _Control(
      search: SettingsSearchItem.themeMode,
      'Auto dark window: end time',
      writers: {'updateAutoTheme'},
      columns: {'autoDarkEndMinutes'},
      seed: autoScheduled,
      act: (t) => pickNightTime(t, start: false, hour: 6, minute: 45),
      effect: (c) =>
          expect(c.read(autoDarkScheduleProvider).endMinutes, 6 * 60 + 45),
    ),
    _Control(
      search: SettingsSearchItem.themeMode,
      'Auto presets: switch',
      writers: {'updateAutoLooks'},
      columns: {'autoLooksEnabled'},
      seed: (db) => db.appSettingsDao.updateThemeMode('system'),
      act: (t) => tap(t, find.text(l10n.appearanceAutoLooksLabel)),
      effect: (c) => expect(c.read(autoLooksEnabledProvider), isTrue),
    ),
    for (final (name, key, column) in <(String, String, String)>[
      ('Light Mode', 'Light', 'autoLightLookId'),
      ('Dark Mode', 'Dark', 'autoDarkLookId'),
    ])
      _Control(
        search: SettingsSearchItem.themeMode,
        'Auto presets: $name',
        writers: {'updateAutoLooks'},
        columns: {column},
        seed: (db) async {
          await db.appSettingsDao.updateThemeMode('system');
          await db.appSettingsDao.updateAutoLooks(enabled: true);
        },
        act: (t) async {
          await tap(t, find.byKey(ValueKey<String>('auto${key}LookDropdown')));
          await tap(t, find.text('Base').last);
        },
        effect: (c) => expect(
          c.read(
            key == 'Light' ? autoLightLookIdProvider : autoDarkLookIdProvider,
          ),
          c.read(appearanceLooksControllerProvider).looks.single.id,
        ),
      ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Night Schedule: switch',
      writers: {'updateNightSchedule'},
      columns: {'nightScheduleEnabled'},
      fields: {'nightScheduleEnabled'},
      // The band's tab strip repeats the label: take the row's.
      act: (t) => tap(
        t,
        find.descendant(
          of: find.byType(SwitchListTile),
          matching: find.text(l10n.appearanceNightScheduleLabel),
        ),
      ),
      effect: (c) => expect(c.read(nightScheduleProvider).enabled, isTrue),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Night Schedule: start time',
      writers: {'updateNightSchedule'},
      columns: {'nightScheduleStartMinutes'},
      fields: {'nightScheduleStartMinutes'},
      seed: nightOn,
      act: (t) => pickNightTime(t, start: true, hour: 19, minute: 30),
      effect: (c) =>
          expect(c.read(nightScheduleProvider).startMinutes, 19 * 60 + 30),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Night Schedule: end time',
      writers: {'updateNightSchedule'},
      columns: {'nightScheduleEndMinutes'},
      fields: {'nightScheduleEndMinutes'},
      seed: nightOn,
      act: (t) => pickNightTime(t, start: false, hour: 6, minute: 15),
      effect: (c) =>
          expect(c.read(nightScheduleProvider).endMinutes, 6 * 60 + 15),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Accent: a preset',
      writers: {'updateColorSchemeSeed'},
      columns: {'colorSchemeSeed'},
      fields: {'colorSchemeSeed'},
      act: (t) => tap(
        t,
        find.byKey(ValueKey<String>('colorChip-preset-${presetValue(2)}')),
      ),
      effect: (c) => expect(c.read(colorSchemeSeedProvider), presetValue(2)),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Accent: Default',
      writers: {'updateColorSchemeSeed'},
      columns: {'colorSchemeSeed'},
      fields: {'colorSchemeSeed'},
      seed: (db) => db.appSettingsDao.updateColorSchemeSeed(presetValue(2)),
      act: (t) =>
          tap(t, find.byKey(const ValueKey<String>('colorChip-default'))),
      effect: (c) => expect(c.read(colorSchemeSeedProvider), isNull),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Accent: custom colour (Apply)',
      writers: {'updateColorSchemeSeed'},
      columns: {'colorSchemeSeed'},
      fields: {'colorSchemeSeed'},
      act: (t) => pickHex(t, '3366CC', l10n.appearanceColorPickerApply),
      effect: (c) => expect(c.read(colorSchemeSeedProvider), 0xFF3366CC),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Accent: custom colour (Save as preset)',
      writers: {'updateColorSchemeSeed', 'updateCustomColorPresets'},
      columns: {'colorSchemeSeed', 'customColorPresets'},
      fields: {'colorSchemeSeed'},
      act: (t) => pickHex(t, '3366CC', l10n.appearanceColorPickerSave),
      effect: (c) {
        expect(c.read(colorSchemeSeedProvider), 0xFF3366CC);
        expect(settings().customColorPresets, [0xFF3366CC]);
      },
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Accent: delete the selected custom preset',
      writers: {'updateCustomColorPresets', 'updateColorSchemeSeed'},
      columns: {'colorSchemeSeed', 'customColorPresets'},
      fields: {'colorSchemeSeed'},
      seed: (db) async {
        await db.appSettingsDao.updateCustomColorPresets('[${0xFF3366CC}]');
        await db.appSettingsDao.updateColorSchemeSeed(0xFF3366CC);
      },
      act: (t) async {
        await t.longPress(
          find.byKey(ValueKey<String>('colorChip-custom-${0xFF3366CC}')),
        );
        await settle(t);
        await tap(t, find.text(l10n.appearanceColorDeletePreset).last);
      },
      effect: (c) {
        expect(c.read(colorSchemeSeedProvider), isNull);
        expect(settings().customColorPresets, isEmpty);
      },
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Accent: delete another custom preset',
      writers: {'updateCustomColorPresets'},
      columns: {'customColorPresets'},
      seed: (db) async {
        await db.appSettingsDao.updateCustomColorPresets('[${0xFF3366CC}]');
      },
      act: (t) async {
        await t.longPress(
          find.byKey(ValueKey<String>('colorChip-custom-${0xFF3366CC}')),
        );
        await settle(t);
        await tap(t, find.text(l10n.appearanceColorDeletePreset).last);
      },
      effect: (c) => expect(settings().customColorPresets, isEmpty),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Dynamic Album Color',
      writers: {'updateDynamicAlbumColorEnabled'},
      columns: {'dynamicAlbumColorEnabled'},
      fields: {'dynamicAlbumColorEnabled'},
      act: (t) => tap(
        t,
        find.descendant(
          of: find.byType(SwitchListTile),
          matching: find.text(l10n.appearanceDynamicAlbumColorLabel),
        ),
      ),
      effect: (c) => expect(c.read(dynamicAlbumColorEnabledProvider), isTrue),
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Album Art Shade',
      writers: {'updateAlbumArtShade'},
      columns: {'albumArtShade'},
      fields: {'albumArtShade'},
      act: (t) =>
          tap(t, find.byKey(const ValueKey<String>('albumArtShadeSwitch'))),
      effect: (c) {
        expect(c.read(albumArtShadeProvider), isTrue);
        expect(c.read(albumTitleShadeModeProvider), AlbumTitleShade.dark);
      },
    ),
    _Control(
      search: SettingsSearchItem.colorScheme,
      'Album Art Shade: Use Cover Color',
      writers: {'updateAlbumArtColoredShade'},
      columns: {'albumArtColoredShade'},
      fields: {'albumArtColoredShade'},
      seed: (db) => db.appSettingsDao.updateAlbumArtShade(enabled: true),
      act: (t) => tap(
        t,
        find.byKey(const ValueKey<String>('albumArtCoverColorSwitch')),
      ),
      effect: (c) {
        expect(c.read(albumArtColoredShadeProvider), isTrue);
        expect(c.read(albumTitleShadeModeProvider), AlbumTitleShade.color);
      },
    ),

    // Shape & Layout
    _Control(
      search: null,
      'Flat Surfaces',
      page: _Page.shape,
      writers: {'updateFlatSurfaces'},
      columns: {'flatSurfaces'},
      fields: {'flatSurfaces'},
      act: (t) => tap(t, find.text(l10n.appearanceFlatSurfacesLabel)),
      effect: (c) => expect(c.read(flatSurfacesProvider), isTrue),
    ),
    for (final (name, key, test)
        in <(String, String, bool Function(FlatAreas))>[
          (
            'surfaces',
            'flatAreaSurfaces',
            (a) => !a.surfaces && a.nowPlaying && a.artworkText,
          ),
          (
            'Now Playing',
            'flatAreaNowPlaying',
            (a) => a.surfaces && !a.nowPlaying && a.artworkText,
          ),
          (
            'text over artwork',
            'flatAreaArtworkText',
            (a) => a.surfaces && a.nowPlaying && !a.artworkText,
          ),
        ])
      _Control(
        search: null,
        'Flat area: $name',
        page: _Page.shape,
        writers: {'updateFlatAreas'},
        columns: {'flatAreas'},
        fields: {'flatAreas'},
        seed: (db) => db.appSettingsDao.updateFlatSurfaces(enabled: true),
        act: (t) => tap(t, find.byKey(ValueKey<String>(key))),
        effect: (c) => expect(test(c.read(flatAreasProvider)), isTrue),
      ),
    for (final (name, label) in <(String, String)>[
      ('soft', l10n.appearanceCornerStyleSoft),
      ('square', l10n.appearanceCornerStyleSquare),
    ])
      _Control(
        search: null,
        'Corner style: $name',
        page: _Page.shape,
        writers: {'updateCornerStyle'},
        columns: {'cornerStyle'},
        fields: {'cornerStyle'},
        act: (t) => tap(t, inSelector('cornerStyleSelector', label)),
        effect: (c) => expect(c.read(cornerStyleProvider).name, name),
      ),
    _Control(
      search: null,
      'Corner style: Pill',
      page: _Page.shape,
      writers: {'updateCornerStyle'},
      columns: {'cornerStyle'},
      fields: {'cornerStyle'},
      seed: (db) => db.appSettingsDao.updateCornerStyle('square'),
      act: (t) => tap(
        t,
        inSelector('cornerStyleSelector', l10n.appearanceCornerStyleRounded),
      ),
      effect: (c) => expect(c.read(cornerStyleProvider).name, 'rounded'),
    ),
    _Control(
      search: null,
      'Cover art shape: Rounded',
      page: _Page.shape,
      writers: {'updateCoverArtShape'},
      columns: {'coverArtShape'},
      fields: {'coverArtShape'},
      seed: (db) => db.appSettingsDao.updateCoverArtShape('square'),
      act: (t) => tap(
        t,
        shape(l10n.appearanceCoverArtShapeSubLabel, l10n.shapeRounded),
      ),
      effect: (c) => expect(c.read(coverArtShapeProvider), 'rounded'),
    ),
    _Control(
      search: null,
      'Cover art shape: Square',
      page: _Page.shape,
      writers: {'updateCoverArtShape'},
      columns: {'coverArtShape'},
      fields: {'coverArtShape'},
      seed: (db) => db.appSettingsDao.updateCoverArtShape('rounded'),
      act: (t) =>
          tap(t, shape(l10n.appearanceCoverArtShapeSubLabel, l10n.shapeSquare)),
      effect: (c) => expect(c.read(coverArtShapeProvider), 'square'),
    ),
    for (final (name, label) in <(String, String)>[
      ('square', l10n.shapeSquare),
      ('circle', l10n.shapeCircle),
    ])
      _Control(
        search: null,
        'Now Playing art shape: $name',
        page: _Page.shape,
        writers: {'updateNowPlayingArtShape'},
        columns: {'nowPlayingArtShape'},
        fields: {'nowPlayingArtShape'},
        act: (t) => tap(t, shape(l10n.appearanceNpArtShapeLabel, label)),
        effect: (c) => expect(c.read(nowPlayingArtShapeProvider), name),
      ),
    for (final (name, label) in <(String, String)>[
      ('square', l10n.shapeSquare),
      ('rounded', l10n.shapeRounded),
    ])
      _Control(
        search: null,
        'Artist card shape: $name',
        page: _Page.shape,
        writers: {'updateArtistCardShape'},
        columns: {'artistCardShape'},
        fields: {'artistCardShape'},
        act: (t) => tap(t, shape(l10n.appearanceArtistCardShapeLabel, label)),
        effect: (c) => expect(c.read(artistCardShapeProvider), name),
      ),
    for (final (name, label) in <(String, String)>[
      ('small', l10n.appearanceArtworkSizeSmall),
      ('medium', l10n.appearanceArtworkSizeMedium),
      ('large', l10n.appearanceArtworkSizeLarge),
    ])
      _Control(
        search: SettingsSearchItem.artworkSize,
        'Artwork size: $name',
        page: _Page.layout,
        writers: {'updateGridArtworkSize'},
        columns: {'gridArtworkSize'},
        fields: {'gridArtworkSize'},
        act: (t) => tap(t, artworkSegment(label)),
        effect: (c) => expect(c.read(gridArtworkSizeProvider).name, name),
      ),
    _Control(
      search: SettingsSearchItem.artworkSize,
      'Artwork size: Auto',
      page: _Page.layout,
      writers: {'updateGridArtworkSize'},
      columns: {'gridArtworkSize'},
      fields: {'gridArtworkSize'},
      seed: (db) => db.appSettingsDao.updateGridArtworkSize('large'),
      act: (t) => tap(t, artworkSegment(l10n.appearanceGridDensityAuto)),
      effect: (c) => expect(c.read(gridArtworkSizeProvider).name, 'auto'),
    ),
    _Control(
      search: SettingsSearchItem.artworkSize,
      'Density: Compact',
      page: _Page.layout,
      writers: {'updateDensity'},
      columns: {'homeDensity'},
      fields: {'density'},
      act: (t) =>
          tap(t, inSelector('densitySelector', l10n.appearanceDensityCompact)),
      effect: (c) => expect(c.read(densityProvider).storageKey, 'compact'),
    ),
    _Control(
      search: SettingsSearchItem.artworkSize,
      'Density: Comfortable',
      page: _Page.layout,
      writers: {'updateDensity'},
      columns: {'homeDensity'},
      fields: {'density'},
      seed: (db) => db.appSettingsDao.updateDensity(NavisDensity.compact),
      act: (t) => tap(
        t,
        inSelector('densitySelector', l10n.appearanceDensityComfortable),
      ),
      effect: (c) => expect(c.read(densityProvider).storageKey, 'comfortable'),
    ),
    _Control(
      search: SettingsSearchItem.artistView,
      'Artist view: List',
      page: _Page.layout,
      writers: {'updateArtistViewMode'},
      columns: {'artistViewMode'},
      fields: {'artistViewMode'},
      act: (t) => tap(t, find.text(l10n.appearanceArtistViewModeList)),
      effect: (c) => expect(c.read(artistViewModeProvider), 'list'),
    ),
    _Control(
      search: SettingsSearchItem.artistView,
      'Artist view: Grid',
      page: _Page.layout,
      writers: {'updateArtistViewMode'},
      columns: {'artistViewMode'},
      fields: {'artistViewMode'},
      seed: (db) => db.appSettingsDao.updateArtistViewMode('list'),
      act: (t) => tap(t, find.text(l10n.appearanceArtistViewModeGrid)),
      effect: (c) => expect(c.read(artistViewModeProvider), 'grid'),
    ),

    // Now Playing
    for (final (name, label) in <(String, String)>[
      ('artwork', l10n.appearanceNowPlayingBackgroundArtwork),
      ('plain', l10n.appearanceNowPlayingBackgroundPlain),
    ])
      _Control(
        search: SettingsSearchItem.artworkSize,
        'Now Playing background: $name',
        page: _Page.layout,
        writers: {'updateNowPlayingBackground'},
        columns: {'nowPlayingBackground'},
        fields: {'nowPlayingBackground'},
        // Artwork is the default, so start from Plain to see a write.
        seed: name == 'artwork'
            ? (db) => db.appSettingsDao.updateNowPlayingBackground('plain')
            : null,
        act: (t) => tap(t, inSelector('nowPlayingBackgroundSelector', label)),
        effect: (c) =>
            expect(c.read(nowPlayingBackgroundProvider).storageKey, name),
      ),
    _Control(
      search: SettingsSearchItem.artworkSize,
      'Now Playing background: Art-Tinted',
      page: _Page.layout,
      writers: {'updateNowPlayingBackground'},
      columns: {'nowPlayingBackground'},
      fields: {'nowPlayingBackground'},
      seed: (db) => db.appSettingsDao.updateNowPlayingBackground('plain'),
      act: (t) => tap(
        t,
        inSelector(
          'nowPlayingBackgroundSelector',
          l10n.appearanceNowPlayingBackgroundTinted,
        ),
      ),
      effect: (c) =>
          expect(c.read(nowPlayingBackgroundProvider).storageKey, 'tinted'),
    ),

    for (final (name, label) in <(String, String)>[
      ('classic', l10n.appearanceNowPlayingLayoutClassic),
      ('coverFirst', l10n.appearanceNowPlayingLayoutModern),
    ])
      _Control(
        search: SettingsSearchItem.nowPlayingLayout,
        'Now Playing Layout: $name',
        page: _Page.layout,
        writers: {'updateNowPlayingLayout'},
        columns: {'nowPlayingLayout'},
        fields: {'nowPlayingLayout'},
        // Modern is the default, so start from Classic to see a write.
        seed: name == 'coverFirst'
            ? (db) => db.appSettingsDao.updateNowPlayingLayout('classic')
            : null,
        act: (t) => tap(t, inSelector('nowPlayingLayoutSelector', label)),
        effect: (c) => expect(
          c.read(appSettingsProvider).asData?.value.nowPlayingLayout,
          name,
        ),
      ),

    _Control(
      search: SettingsSearchItem.nowPlayingTitleAlign,
      'Title Alignment: Aligned',
      page: _Page.layout,
      writers: {'updateNowPlayingTitleAlign'},
      columns: {'nowPlayingTitleAlign'},
      fields: {'nowPlayingTitleAlign'},
      act: (t) => tap(
        t,
        inSelector(
          'nowPlayingTitleAlignSelector',
          l10n.appearanceNowPlayingTitleAlignStart,
        ),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.nowPlayingTitleAlign,
        'start',
      ),
    ),

    _Control(
      search: SettingsSearchItem.nowPlayingFullCover,
      'Show Full Cover',
      page: _Page.layout,
      writers: {'updateNowPlayingFullCover'},
      columns: {'nowPlayingFullCover'},
      fields: {'nowPlayingFullCover'},
      act: (t) => tap(
        t,
        find.byKey(const ValueKey<String>('nowPlayingFullCoverSwitch')),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.nowPlayingFullCover,
        isTrue,
      ),
    ),
    _Control(
      search: SettingsSearchItem.nowPlayingCardEffect,
      'Card Effect: Glow',
      page: _Page.layout,
      writers: {'updateNowPlayingCardEffect'},
      columns: {'nowPlayingCardEffect'},
      fields: {'nowPlayingCardEffect'},
      seed: (db) => db.appSettingsDao.updateNowPlayingFullCover(enabled: true),
      act: (t) => tap(
        t,
        inSelector(
          'nowPlayingCardEffectSelector',
          l10n.appearanceNowPlayingCardEffectGlow,
        ),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.nowPlayingCardEffect,
        NowPlayingCardEffect.glow,
      ),
    ),
    _Control(
      search: SettingsSearchItem.nowPlayingPushStatusBar,
      'Push Status Bar Down',
      page: _Page.layout,
      writers: {'updateNowPlayingPushStatusBar'},
      columns: {'nowPlayingPushStatusBar'},
      fields: {'nowPlayingPushStatusBar'},
      act: (t) => tap(
        t,
        find.byKey(const ValueKey<String>('nowPlayingPushStatusBarSwitch')),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.nowPlayingPushStatusBar,
        isTrue,
      ),
    ),

    for (final (name, label) in <(String, String)>[
      ('square', l10n.shapeSquare),
      ('circle', l10n.shapeCircle),
    ])
      _Control(
        search: SettingsSearchItem.miniPlayerArtShape,
        'Mini Player art shape: $name',
        page: _Page.layout,
        writers: {'updateMiniPlayerArtShape'},
        columns: {'miniPlayerArtShape'},
        fields: {'miniPlayerArtShape'},
        act: (t) =>
            tap(t, shape(l10n.appearanceMiniPlayerArtShapeLabel, label)),
        effect: (c) => expect(c.read(miniPlayerArtShapeProvider), name),
      ),

    _Control(
      search: SettingsSearchItem.lyricsModeStyle,
      'Lyrics Style: Immersive',
      page: _Page.layout,
      desktop: true,
      writers: {'updateLyricsModeStyle'},
      columns: {'lyricsModeStyle'},
      fields: {'lyricsModeStyle'},
      act: (t) => tap(
        t,
        inSelector(
          'lyricsModeStyleSelector',
          l10n.appearanceLyricsModeStyleImmersive,
        ),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.lyricsModeStyle,
        'immersive',
      ),
    ),

    // Compact is a segment (from Floating it writes `compact`).
    _Control(
      search: SettingsSearchItem.miniPlayerStyle,
      'Mini Player Style: compact',
      page: _Page.layout,
      writers: {'updateMiniPlayerStyle'},
      columns: {'miniPlayerStyle'},
      fields: {'miniPlayerStyle'},
      act: (t) => tap(
        t,
        inSelector(
          'miniPlayerStyleSelector',
          l10n.appearanceMiniPlayerStyleCompact,
        ),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.miniPlayerStyle,
        'compact',
      ),
    ),

    // Navigation is not in the Look snapshot: no Look field changes.
    _Control(
      search: SettingsSearchItem.navBarStyle,
      'Nav Bar Style: slim',
      page: _Page.layout,
      writers: {'updateNavBarStyle'},
      columns: {'navBarStyle'},
      act: (t) => tap(t, inSelector('navBarStyleSelector', 'Slim Bar')),
      effect: (c) =>
          expect(c.read(appSettingsProvider).asData?.value.navBarStyle, 'slim'),
    ),
    _Control(
      search: SettingsSearchItem.floatingNavLabels,
      'Floating Nav Labels: Icons Only',
      page: _Page.layout,
      writers: {'updateFloatingNavLabels'},
      columns: {'floatingNavLabels'},
      act: (t) => tap(t, inSelector('floatingNavLabelsSelector', 'Icons Only')),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.floatingNavLabels,
        'icons',
      ),
    ),
    _Control(
      search: SettingsSearchItem.playerSeparation,
      'Player Separation: Plate',
      page: _Page.layout,
      writers: {'updatePlayerSeparation'},
      columns: {'playerSeparation'},
      act: (t) => tap(t, inSelector('playerSeparationSelector', 'Plate')),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.playerSeparation,
        'plate',
      ),
    ),
    _Control(
      search: SettingsSearchItem.navHideOnScroll,
      'Hide on Scroll',
      page: _Page.layout,
      writers: {'updateNavHideOnScroll'},
      columns: {'navHideOnScroll'},
      act: (t) =>
          tap(t, find.byKey(const ValueKey<String>('navHideOnScrollSwitch'))),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.navHideOnScroll,
        isTrue,
      ),
    ),

    // Only the style is a Look field; mode, handle and the two stored/desktop
    // switches are not.
    _Control(
      search: SettingsSearchItem.waveformSeekBar,
      'Waveform Seek Bar: Off',
      page: _Page.layout,
      writers: {'updateWaveformSeekBar'},
      columns: {'waveformSeekBar'},
      act: (t) => tap(
        t,
        inSelector('waveformSeekBarSelector', l10n.appearanceWaveformModeOff),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.waveformSeekBar,
        'off',
      ),
    ),
    _Control(
      search: SettingsSearchItem.waveformStyle,
      'Waveform Style: Mirrored',
      page: _Page.layout,
      writers: {'updateWaveformStyle'},
      columns: {'waveformStyle'},
      fields: {'waveformStyle'},
      act: (t) => tap(
        t,
        inSelector(
          'waveformStyleSelector',
          l10n.appearanceWaveformStyleMirrored,
        ),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.waveformStyle,
        'mirrored',
      ),
    ),
    _Control(
      search: SettingsSearchItem.waveformShowHandle,
      'Show Seek Handle',
      page: _Page.layout,
      writers: {'updateWaveformShowHandle'},
      columns: {'waveformShowHandle'},
      act: (t) => tap(
        t,
        find.byKey(const ValueKey<String>('waveformShowHandleSwitch')),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.waveformShowHandle,
        isTrue,
      ),
    ),
    _Control(
      search: SettingsSearchItem.waveformStoredOffWifi,
      'Keep Saved Waveforms Off Wi-Fi',
      page: _Page.layout,
      writers: {'updateWaveformStoredOffWifi'},
      columns: {'waveformStoredOffWifi'},
      act: (t) => tap(
        t,
        find.byKey(const ValueKey<String>('waveformStoredOffWifiSwitch')),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.waveformStoredOffWifi,
        isFalse,
      ),
    ),
    _Control(
      search: SettingsSearchItem.waveformDesktopBar,
      'Desktop player bar waveform',
      page: _Page.desktop,
      desktop: true,
      writers: {'updateWaveformDesktopBar'},
      columns: {'waveformDesktopBar'},
      act: (t) => tap(
        t,
        find.byKey(const ValueKey<String>('waveformDesktopBarSwitch')),
      ),
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.waveformDesktopBar,
        isTrue,
      ),
    ),

    for (final v in const ['edgeLine', 'fill', 'coverRing', 'off'])
      _Control(
        search: SettingsSearchItem.miniPlayerProgress,
        'Mini Player Progress: $v',
        page: _Page.layout,
        writers: {'updateMiniPlayerProgress'},
        columns: {'miniPlayerProgress'},
        fields: {'miniPlayerProgress'},
        act: (t) =>
            tap(t, find.byKey(ValueKey<String>('miniPlayerProgress-$v'))),
        effect: (c) => expect(
          c.read(appSettingsProvider).asData?.value.miniPlayerProgress,
          v,
        ),
      ),

    // Not part of a Look: the Look must stay selected.
    _Control(
      search: SettingsSearchItem.keepVersions,
      'Keep Song Versions Visible',
      page: _Page.interface,
      writers: {'updateKeepTitleVersionVisible'},
      columns: {'keepTitleVersionVisible'},
      act: (t) => tap(t, find.text(l10n.appearanceKeepTitleVersionLabel)),
      effect: (c) => expect(c.read(keepTitleVersionVisibleProvider), isFalse),
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Home: automatic recommendations',
      page: _Page.interface,
      writers: {'updateHomeRecommendationsAutoAdvance'},
      columns: {'homeRecommendationsAutoAdvance'},
      act: (t) async {
        await tap(t, find.text(l10n.appearanceRecommendationsAutoAdvance));
      },
      effect: (c) =>
          expect(c.read(homeRecommendationsAutoAdvanceProvider), isTrue),
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Home: recommendation interval',
      page: _Page.interface,
      writers: {'updateHomeRecommendationsIntervalSeconds'},
      columns: {'homeRecommendationsIntervalSeconds'},
      seed: (db) =>
          db.appSettingsDao.updateHomeRecommendationsAutoAdvance(enabled: true),
      act: (t) => tap(
        t,
        find.descendant(
          of: find.byKey(const ValueKey('recommendationsIntervalSelector')),
          matching: find.text(
            l10n.appearanceRecommendationsIntervalSeconds(12),
          ),
        ),
      ),
      effect: (c) => expect(c.read(homeRecommendationsIntervalProvider), 12),
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Home: hide a section',
      page: _Page.interface,
      writers: {'updateHomeSectionsHidden'},
      columns: {'homeSectionsHidden'},
      act: (t) async {
        await openHomeSections(t);
        await tap(
          t,
          find
              .descendant(
                of: find.widgetWithText(
                  ListTile,
                  l10n.homeSectionRecentlyAdded,
                ),
                matching: find.byType(Switch),
              )
              .first,
        );
      },
      effect: (c) => expect(
        HomeSectionIds.resolveHidden(c.read(homeSectionsHiddenProvider)),
        contains('recently_added'),
      ),
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Home: show a hidden section',
      page: _Page.interface,
      writers: {'updateHomeSectionsHidden'},
      columns: {'homeSectionsHidden'},
      seed: (db) => db.appSettingsDao.updateHomeSectionsHidden(hiddenOnce),
      act: (t) async {
        await openHomeSections(t);
        await tap(
          t,
          find
              .descendant(
                of: find.widgetWithText(
                  ListTile,
                  l10n.homeSectionRecentlyAdded,
                ),
                matching: find.byType(Switch),
              )
              .first,
        );
      },
      // Nothing hidden is a saved choice, not the built-in default. Only the
      // never-seen Random Albums section stays hidden.
      effect: (c) => expect(
        HomeSectionIds.resolveHidden(c.read(homeSectionsHiddenProvider)),
        ['random_album_list'],
      ),
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      // Random Albums is hidden by default and was never in a saved list, so
      // showing it must also save the order or it resolves hidden again.
      'Home: show a never-seen hidden section',
      page: _Page.interface,
      writers: {'updateHomeSectionsHidden', 'updateHomeSectionOrder'},
      columns: {'homeSectionsHidden', 'homeSectionOrder'},
      act: (t) async {
        await openHomeSections(t);
        await tap(
          t,
          find
              .descendant(
                of: find.widgetWithText(
                  ListTile,
                  l10n.homeSectionRandomAlbumList,
                ),
                matching: find.byType(Switch),
              )
              .first,
        );
      },
      effect: (c) => expect(
        HomeSectionIds.resolveHidden(
          c.read(homeSectionsHiddenProvider),
          persistedOrder: c.read(homeSectionOrderProvider),
        ),
        isNot(contains(HomeSectionIds.randomAlbumList)),
      ),
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Home: reorder sections',
      page: _Page.interface,
      writers: {'updateHomeSectionOrder'},
      columns: {'homeSectionOrder'},
      act: (t) async {
        await openHomeSections(t);
        await t.drag(
          find
              .descendant(
                of: find.widgetWithText(
                  ListTile,
                  l10n.homeSectionRecentlyAdded,
                ),
                matching: find.byIcon(Icons.drag_handle),
              )
              .first,
          const Offset(0, 120),
        );
        await settle(t);
      },
      effect: (c) => expect(
        HomeSectionIds.resolveOrder(settings().homeSectionOrder)
            .indexOf('recently_added'),
        greaterThan(HomeSectionIds.defaultOrder.indexOf('recently_added')),
      ),
    ),
    for (final (name, column, section) in <(String, String, String)>[
      ('Albums', 'showAlbumsPage', 'albums'),
      ('Liked', 'showLikedPage', 'liked'),
      ('Artists', 'showArtistsPage', 'artists'),
      ('Genres', 'showGenresPage', 'genres'),
      ('Playlists', 'showPlaylistsPage', 'playlists'),
      ('Radio', 'showRadioPage', 'radio'),
    ])
      _Control(
        search: SettingsSearchItem.libraryPages,
        'Pages: hide $name',
        page: _Page.interface,
        writers: {
          'updateShowAlbumsPage',
          'updateShowLikedPage',
          'updateShowArtistsPage',
          'updateShowGenresPage',
          'updateShowPlaylistsPage',
          'updateShowRadioPage',
        },
        columns: {column},
        act: (t) async {
          await tap(
            t,
            find.descendant(
              of: find.byKey(ValueKey<String>('library-page-$section')),
              matching: find.byType(Switch),
            ),
          );
        },
        effect: (c) => expect(
          c.read(visibleLibrarySectionsProvider).map((s) => s.name),
          isNot(contains(section)),
        ),
      ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Pages: reorder',
      page: _Page.interface,
      writers: {'updateLibraryPageOrder'},
      columns: {'libraryPageOrder'},
      act: (t) async {
        await t.drag(
          find.descendant(
            of: find.byKey(const ValueKey<String>('library-page-albums')),
            matching: find.byIcon(Icons.drag_handle),
          ),
          const Offset(0, 170),
        );
        await settle(t);
      },
      effect: (c) =>
          expect(c.read(libraryPageOrderProvider).first.name, isNot('albums')),
    ),
    // Downloaded has no column of its own: its switch is the `!downloaded`
    // marker in the stored page order, and a reorder must keep it.
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Pages: hide Downloaded',
      page: _Page.interface,
      writers: {'updateLibraryPageOrder'},
      columns: {'libraryPageOrder'},
      act: (t) async {
        await tap(
          t,
          find.descendant(
            of: find.byKey(const ValueKey<String>('library-page-downloaded')),
            matching: find.byType(Switch),
          ),
        );
      },
      effect: (c) {
        expect(
          c.read(visibleLibrarySectionsProvider),
          isNot(contains(LibrarySection.downloaded)),
        );
        expect(
          c.read(appSettingsProvider).requireValue.libraryPageOrder,
          contains(hiddenDownloadedPageMarker),
        );
      },
    ),
    _Control(
      search: SettingsSearchItem.libraryPages,
      'Pages: reorder keeps Downloaded hidden',
      page: _Page.interface,
      writers: {'updateLibraryPageOrder'},
      columns: {'libraryPageOrder'},
      seed: (db) => db.appSettingsDao.updateLibraryPageOrder(
        encodeLibraryPageOrder(defaultLibraryPageOrder, downloadedHidden: true),
      ),
      act: (t) async {
        await t.drag(
          find.descendant(
            of: find.byKey(const ValueKey<String>('library-page-albums')),
            matching: find.byIcon(Icons.drag_handle),
          ),
          const Offset(0, 170),
        );
        await settle(t);
      },
      effect: (c) {
        expect(c.read(libraryPageOrderProvider).first.name, isNot('albums'));
        expect(
          c.read(appSettingsProvider).requireValue.libraryPageOrder,
          contains(hiddenDownloadedPageMarker),
        );
        expect(
          c.read(visibleLibrarySectionsProvider),
          isNot(contains(LibrarySection.downloaded)),
        );
      },
    ),
    for (final (name, value) in <(String, String)>[
      // Default is the stored default: tapping it writes nothing new.
      ('Icons', 'icons'),
    ])
      _Control(
        search: SettingsSearchItem.navbar,
        'Desktop navigation: $name',
        page: _Page.desktop,
        desktop: true,
        writers: {'updateDesktopNavbarStyle'},
        columns: {'desktopNavbarStyle'},
        act: (t) async {
          await tap(t, find.text(l10n.desktopNavbarStyleLabel));
          await tap(
            t,
            find.byKey(ValueKey<String>('desktop-navbar-style-$value')),
          );
        },
        effect: (c) => expect(c.read(desktopNavbarStyleProvider), value),
      ),
    _Control(
      search: SettingsSearchItem.sidePanelStyle,
      'Desktop side panel: Floating',
      page: _Page.desktop,
      desktop: true,
      writers: {'updateDesktopSidePanelStyle'},
      columns: {'desktopSidePanelStyle'},
      act: (t) async {
        await tap(t, find.text(l10n.desktopSidePanelStyleLabel));
        await tap(
          t,
          find.byKey(
            const ValueKey<String>('desktop-side-panel-style-floating'),
          ),
        );
      },
      effect: (c) => expect(
        c.read(appSettingsProvider).asData?.value.desktopSidePanelStyle,
        'floating',
      ),
    ),
    _Control(
      search: SettingsSearchItem.navbar,
      'Desktop navigation: Collapse Sidebar',
      page: _Page.desktop,
      desktop: true,
      writers: {'updateDesktopNavbarAutohide'},
      columns: {'desktopNavbarAutohide'},
      act: (t) async {
        await tap(t, find.text(l10n.desktopNavbarAutohideLabel));
      },
      effect: (c) => expect(c.read(desktopNavbarAutohideProvider), isTrue),
    ),
  ];

  // ── the audit ────────────────────────────────────────────────────────────

  test('every audited control is reachable from Settings search', () {
    for (final c in controls) {
      final item = c.search;
      if (item == null) {
        // Shape has no search targets yet (they wait for the Shape page).
        expect(c.page, _Page.shape, reason: c.name);
        continue;
      }
      expect(item.location, switch (c.page) {
        _Page.colors => AppearancePage.colors.location,
        _Page.layout => AppearancePage.layout.location,
        _Page.shape => AppearancePage.shape.location,
        _Page.interface => SettingsPage.interface.location,
        _Page.desktop => SettingsPage.desktop.location,
      }, reason: c.name);
    }
  });

  group('Appearance and Interface controls', () {
    for (final control in controls) {
      testWidgets('${control.page.name}: ${control.name}', (tester) async {
        final onAppearance = control.page.onAppearance;
        // The page rule: Interface holds no Look field.
        expect(
          onAppearance || control.fields.isEmpty,
          isTrue,
          reason: 'an Interface control writes a Look field',
        );
        await pumpPage(
          tester,
          seed: control.seed,
          desktop: control.desktop,
          page: control.page,
        );
        await saveBaseLook(tester);
        if (control.page == _Page.colors) {
          expect(
            pickerText(tester),
            'Base',
            reason: 'starts on the saved Look',
          );
        }
        final rowBefore = await row(tester);
        final snapshotBefore = snapshot();

        await control.act(tester);

        // 1. It writes the intended settings, and only those.
        expect(
          changed(rowBefore, await row(tester)),
          control.columns,
          reason: 'columns written',
        );
        // 2. The app-level state reads the new value.
        control.effect(container);
        final snapshotAfter = snapshot();
        expect(
          changed(snapshotBefore, snapshotAfter),
          control.fields,
          reason: 'Look fields changed',
        );

        // 3. A captured change makes the Look Custom and remembers the
        // origin, also after leaving the page and coming back. An Interface
        // change never does: the Look is still selected on Appearance.
        final captured = control.fields.isNotEmpty;
        final label = captured ? 'Base*' : 'Base';
        if (control.page == _Page.colors) expect(pickerText(tester), label);
        await reenter(tester, desktop: control.desktop, page: _Page.colors);
        expect(pickerText(tester), label);
        if (!captured) {
          expect(looks().selectedLookId, looks().looks.single.id);
        }
        expect(looks().originLookId, looks().looks.single.id);

        // 4. The pill's Save is offered exactly then, and saving selects the Look.
        expect(
          find.byKey(const ValueKey<String>('appearanceLookUpdate')),
          captured ? findsOneWidget : findsNothing,
        );
        if (captured) {
          await tap(
            tester,
            find.byKey(const ValueKey<String>('appearanceLookUpdate')),
          );
          expect(pickerText(tester), 'Base');
          expect(
            looks().looks.single.snapshot,
            AppearanceSnapshot.capture(settings()),
          );
          expect(looks().selectedLookId, looks().looks.single.id);
        }
        await releasePage(tester);
      });
    }
  });

  group('coverage guard', () {
    String source(String file) =>
        File('lib/src/features/settings/presentation/$file').readAsStringSync();
    Set<String> writersIn(String file) =>
        RegExp(r'\.(update[A-Z]\w*)\(')
            .allMatches(source(file))
            .map((m) => m.group(1)!)
            .toSet();
    Set<String> writersOf(bool Function(_Control) where) => {
      for (final c in controls.where(where)) ...c.writers,
    };
    // The language picker needs a compile-time flag and a second locale;
    // neither exists, so it is not reachable (see the page).
    // Show Remote Results appears only once a search saw a remote item;
    // interface_settings_screen_test.dart covers it.
    const unreachable = {'updateAppLocale', 'updateShowRemoteSearchResults'};

    test('every writer on the Appearance page has a row there', () {
      expect(
        writersIn('appearance_settings_screen.dart')
            .difference(writersOf((c) => c.page.onAppearance))
            .difference(unreachable),
        isEmpty,
        reason: 'a Appearance control writes a setting that no row exercises',
      );
    });

    test('every writer on the Interface page has a row there', () {
      expect(
        writersIn('interface_settings_screen.dart')
            .difference(writersOf((c) => c.page == _Page.interface))
            .difference(unreachable),
        isEmpty,
        reason: 'an Interface control writes a setting that no row exercises',
      );
    });

    test('every writer on the Desktop page has a row there', () {
      expect(
        writersIn('desktop_settings_screen.dart')
            .difference(writersOf((c) => c.page == _Page.desktop)),
        isEmpty,
        reason: 'a Desktop control writes a setting that no row exercises',
      );
    });

    test(
      'Interface writes no Look field; Appearance holds every Look writer',
      () {
        // (a) every control that changes a Look field is on Appearance
        expect(
          controls.where((c) => c.fields.isNotEmpty && !c.page.onAppearance),
          isEmpty,
        );
        // (b) every Interface control leaves the Look alone
        expect(
          controls.where(
            (c) => c.page == _Page.interface && c.fields.isNotEmpty,
          ),
          isEmpty,
        );
        // (c) no writer in the Interface file is also a Look-field writer
        expect(
          writersIn('interface_settings_screen.dart')
              .intersection(writersOf((c) => c.fields.isNotEmpty)),
          isEmpty,
        );
      },
    );

    test('every Look field has a control, except the stated ones', () {
      final fields = AppearanceSnapshot.capture(
        const AppSettingsModel.defaults(),
      ).toJson().keys.toSet();
      final covered = {for (final c in controls) ...c.fields};
      // albumGridDensity is a legacy column: nothing reads or writes it
      // outside the Look snapshot, and the pages have no control for it.
      const withoutControl = {'albumGridDensity'};
      expect(fields.difference(covered), withoutControl);
      expect(covered.difference(fields), isEmpty);
    });
  });
}
