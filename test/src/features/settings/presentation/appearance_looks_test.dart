import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common/preset_names.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_controller.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_pickers.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

/// Looks at the top of Appearance: saved snapshots of the whole appearance in
/// a picker, acting through the Looks controller against a real settings
/// stream.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final seen = <SetupHighlight>[];
  late NavisDatabase database;
  late ProviderContainer container;
  late AppNoticeController notices;
  ThemeData Function() buildTheme = () => buildDarkTheme(
    resolveColorSchemeSeedColor(null),
    style: NavisColorStyle.pastel,
  );

  setUpAll(() async {
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([inter.load(), icons.load()]);
  });

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    seen.clear();
    buildTheme = () => buildDarkTheme(
      resolveColorSchemeSeedColor(null),
      style: NavisColorStyle.pastel,
    );
    notices = AppNoticeController();
    addTearDown(notices.dispose);
  });

  void openContainer(Set<SetupHighlight> highlights) {
    container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          pendingSetupHighlightsProvider.overrideWithValue(highlights),
          nowProvider.overrideWithValue(() => DateTime(2026, 10, 10, 23)),
          setupHighlightsServiceProvider.overrideWith(
            (ref) => SetupHighlightsService(
              () async {},
              () async {},
              (option) async => seen.add(option),
            ),
          ),
          customColorPresetsProvider.overrideWithValue(
            const AsyncData(<int>[]),
          ),
        ],
      ),
    );
  }

  Widget app({
    required bool screen,
    AppearancePage page = AppearancePage.colors,
    double? previewColumn,
    double pageColumn = 1280,
  }) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => AppNoticeScope(
        notifier: notices,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              child!,
              // The error toast's Dismiss tooltip needs an Overlay, as in the shell.
              Overlay(
                initialEntries: [
                  OverlayEntry(
                    builder: (_) => AppNoticeHost(controller: notices),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      theme: buildTheme(),
      home: screen
          ? previewColumn == null
                ? AppearanceSettingsScreen(page: page)
                : SettingsPaneScope(
                    pageColumn: pageColumn,
                    previewColumn: previewColumn,
                    child: AppearanceSettingsScreen(page: page),
                  )
          : Scaffold(
              // The page host floats the pill, as on the Appearance pages.
              body: AppearanceLookBarHost(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: RepaintBoundary(
                    key: const ValueKey<String>('looksShot'),
                    child: Builder(
                      builder: (context) => ColoredBox(
                        color: Theme.of(context).colorScheme.surface,
                        child: const AppearanceLooksOption(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ),
  );

  Future<void> settleFirstFrame(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// The option alone, or the whole Appearance screen when [screen] is set.
  Future<void> pump(
    WidgetTester tester, {
    bool screen = false,
    Set<SetupHighlight> highlights = const <SetupHighlight>{},
    Future<void> Function()? seed,
    AppearancePage page = AppearancePage.colors,
    Size? size,
    bool freshInstall = false,
    double? previewColumn,
  }) async {
    setAdaptiveTestViewport(
      tester,
      size ?? (screen ? const Size(390, 1500) : const Size(390, 640)),
    );
    database = createTestDatabase();
    await tester.runAsync(() async {
      await database.appSettingsDao.getSettings();
      if (freshInstall) return;
      await database.appSettingsDao.updateColorStyle('pastel');
      await database.appSettingsDao.updateThemeMode('dark');
    });
    openContainer(highlights);
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    if (seed != null) await tester.runAsync(seed);
    await tester.pumpWidget(
      app(screen: screen, page: page, previewColumn: previewColumn),
    );
    await settleFirstFrame(tester);
  }

  /// A fresh provider container over the same database, as after a restart.
  Future<void> restart(
    WidgetTester tester, {
    bool screen = false,
    AppearancePage page = AppearancePage.colors,
  }) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    openContainer(const <SetupHighlight>{});
    await tester.pumpWidget(app(screen: screen, page: page));
    await settleFirstFrame(tester);
  }

  /// Leaves the page and comes back to it with the same container.
  Future<void> reenter(WidgetTester tester, {bool screen = false}) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(screen: screen));
    await settleFirstFrame(tester);
  }

  Future<void> settleWrites(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  /// Changes appearance settings the way Settings does. Each write gets its
  /// own turn so the stream's re-query, which lives in the fake-async zone,
  /// runs before the next write queues behind it.
  Future<void> change(
    WidgetTester tester,
    List<Future<void> Function()> writes,
  ) async {
    for (final write in writes) {
      await tester.runAsync(write);
      await settleWrites(tester);
    }
    await tester.pumpAndSettle();
  }

  AppearanceLooksState looks() =>
      container.read(appearanceLooksControllerProvider);

  /// Saves the current appearance as a Look through the controller. The write
  /// finishes when the settings stream, which lives in the fake-async zone,
  /// has delivered the row, so the test pumps while it waits.
  Future<void> saveLook(WidgetTester tester, String name) async {
    var done = false;
    final saving = container
        .read(appearanceLooksControllerProvider.notifier)
        .saveAsNew(name)
        .whenComplete(() => done = true);
    for (var i = 0; i < 20 && !done; i++) {
      await settleWrites(tester);
    }
    await saving;
    await tester.pumpAndSettle();
  }

  final input = find.byKey(const ValueKey<String>('appearanceLookNameInput'));
  final actionsButton = find.byKey(
    const ValueKey<String>('appearanceLookActions'),
  );
  Finder chip(String id) =>
      find.byKey(ValueKey<String>('appearanceLookChip-$id'));

  /// The picker's text for values changed away from the Look [name].
  String edited(String name) => '$name*';

  String chipLabel(ChoiceChip chip) =>
      ((chip.label as Semantics).child! as Text).data!;

  /// Every chip's text, in reading order.
  List<String> chipNames(WidgetTester tester) => tester
      .widgetList<ChoiceChip>(find.byType(ChoiceChip))
      .map(chipLabel)
      .toList();

  /// The selected chip's text, else Custom (no chip is selected).
  String pickerText(WidgetTester tester) =>
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .where((chip) => chip.selected)
          .map(chipLabel)
          .firstOrNull ??
      'Custom';

  Future<void> menu(WidgetTester tester, String action) async {
    // Saving as new is the button beside the chips, not a menu item.
    if (action == 'SaveNew') {
      await tester.tap(
        find.byKey(const ValueKey<String>('appearanceLookSaveNew')),
      );
      await tester.pumpAndSettle();
      return;
    }
    // Update and Discard are the pill's Save and X.
    if (action != 'Update' && action != 'Discard') {
      await tester.tap(actionsButton);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(ValueKey<String>('appearanceLook$action')));
    await tester.pumpAndSettle();
    // Saving over a Look says so for a few seconds.
    await tester.pump(const Duration(seconds: 4));
  }

  /// Saves the name dialog. The "Saved as" notice it raises is dismissed
  /// (its timer would outlive the test) unless the test is about it.
  Future<String?> submitName(
    WidgetTester tester,
    String name, {
    bool keepNotice = false,
  }) async {
    await tester.enterText(input, name);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );
    await tester.pump();
    await settleWrites(tester);
    await tester.pumpAndSettle();
    if (!keepNotice) {
      notices.dismiss();
      await tester.pumpAndSettle();
    }
    if (input.evaluate().isEmpty) return null;
    return tester.widget<TextField>(input).decoration?.errorText;
  }

  /// Picks a Look. The Undo notice it raises is dismissed (its timer would
  /// outlive the test) unless the test is about it.
  Future<void> chooseLook(
    WidgetTester tester,
    String name, {
    bool keepNotice = false,
  }) async {
    await tester.tap(
      find.byWidgetPredicate(
        (w) =>
            w is ChoiceChip &&
            chipLabel(w).replaceFirst(RegExp(r'\*$'), '') == name,
      ),
    );
    await tester.pump();
    await settleWrites(tester);
    await tester.pumpAndSettle();
    if (!keepNotice) {
      notices.dismiss();
      await tester.pumpAndSettle();
    }
  }

  group('empty state', () {
    testWidgets('reads Custom and points at the menu for the first save', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('Looks'), findsOneWidget);
      expect(pickerText(tester), 'Custom');
      expect(
        find.text('Save and switch your whole appearance.'),
        findsOneWidget,
      );
      // The Custom bar under the page carries the first save.
      final pill = find.byKey(const ValueKey<String>('appearanceLookPill'));
      expect(
        find.descendant(of: pill, matching: find.text('Custom')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pill, matching: find.text('Unsaved')),
        findsOne,
      );
      expect(
        find.descendant(of: pill, matching: find.text('Save')),
        findsOneWidget,
      );
      // Nothing saved and no starter chosen: the menu has nothing to act on.
      expect(actionsButton, findsNothing);
    });

    testWidgets('golden: empty', (tester) async {
      await pump(tester, size: const Size(390, 308));
      await expectLater(
        find.byKey(const ValueKey<String>('looksShot')),
        matchesGoldenFile('goldens/appearance_looks_empty.png'),
      );
    });
  });

  group('saving', () {
    testWidgets('Save Current as New Look captures the whole appearance and '
        'selects it', (tester) async {
      await pump(tester);
      await menu(tester, 'SaveNew');
      expect(find.text('Look Name'), findsOneWidget);
      expect(await submitName(tester, '  Night Out  '), isNull);

      final saved = looks();
      expect(saved.looks.single.name, 'Night Out');
      expect(saved.selectedLookId, saved.looks.single.id);
      final settings = container.read(appSettingsProvider).requireValue;
      expect(saved.looks.single.snapshot, AppearanceSnapshot.capture(settings));
      expect(pickerText(tester), 'Night Out');
      expect(
        find.text('Save and switch your whole appearance.'),
        findsOneWidget,
      );
    });

    testWidgets('names are validated inline', (tester) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      await menu(tester, 'SaveNew');
      expect(await submitName(tester, ' '), 'Enter a name.');
      expect(
        await submitName(tester, 'night out'),
        'That name is already in use.',
      );
      expect(
        await submitName(tester, 'Default'),
        'That name is reserved. Choose another name.',
      );
      expect(
        await submitName(tester, 'Paper'),
        'That name is reserved. Choose another name.',
      );
      expect(looks().looks, hasLength(1));
    });
  });

  group('with Looks', () {
    testWidgets('golden: a Look selected', (tester) async {
      await pump(tester, size: const Size(390, 400));
      await saveLook(tester, 'Night Out');
      await expectLater(
        find.byKey(const ValueKey<String>('looksShot')),
        matchesGoldenFile('goldens/appearance_looks_selected.png'),
      );
    });

    testWidgets('choosing a Look applies all of it', (tester) async {
      await pump(tester);
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
        () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        () => database.appSettingsDao.updateColorTuning(
          const ColorTuning(vividness: 2, darkDepth: -1),
        ),
      ]);
      await saveLook(tester, 'Crisp');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('rounded'),
        () => database.appSettingsDao.updateColorTuning(ColorTuning.none),
      ]);
      expect(pickerText(tester), edited('Crisp'));
      expect(looks().selectedLookId, isNull);

      await chooseLook(tester, 'Crisp');
      final settings = container.read(appSettingsProvider).requireValue;
      expect(settings.cornerStyle.name, 'square');
      expect(
        settings.colorTuning,
        const ColorTuning(vividness: 2, darkDepth: -1),
      );
      expect(pickerText(tester), 'Crisp');
    });

    group('Undo', () {
      /// A Custom appearance, a saved Look with different values, and the
      /// Custom one's snapshot, so a test can apply the Look and come back.
      Future<AppearanceSnapshot> customThenLook(WidgetTester tester) async {
        await pump(tester);
        await change(tester, [
          () => database.appSettingsDao.updateCornerStyle('square'),
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
          () => database.appSettingsDao.updateColorTuning(
            const ColorTuning(vividness: 2, darkDepth: -1),
          ),
        ]);
        await saveLook(tester, 'Crisp');
        await change(tester, [
          () => database.appSettingsDao.updateCornerStyle('rounded'),
          () => database.appSettingsDao.updateDensity(NavisDensity.comfortable),
          () => database.appSettingsDao.updateColorTuning(
            const ColorTuning(vividness: -3, lightDepth: 1),
          ),
        ]);
        expect(pickerText(tester), edited('Crisp'));
        return AppearanceSnapshot.capture(
          container.read(appSettingsProvider).requireValue,
        );
      }

      AppearanceSnapshot current() => AppearanceSnapshot.capture(
        container.read(appSettingsProvider).requireValue,
      );

      testWidgets('applying a Look offers Undo for six seconds', (
        tester,
      ) async {
        await customThenLook(tester);
        expect(notices.notice, isNull);
        await chooseLook(tester, 'Crisp', keepNotice: true);
        expect(find.text('Applied Crisp'), findsOneWidget);
        expect(find.text('Undo'), findsOneWidget);
        expect(notices.notice?.duration, const Duration(seconds: 6));
        expect(notices.notice?.level, AppNoticeLevel.info);
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
        expect(find.text('Undo'), findsNothing);
      });

      testWidgets('Undo restores every visible setting and Custom comes '
          'back', (tester) async {
        final before = await customThenLook(tester);
        await chooseLook(tester, 'Crisp', keepNotice: true);
        expect(pickerText(tester), 'Crisp');
        expect(current(), isNot(before));

        await tester.tap(find.text('Undo'));
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();

        expect(current(), before);
        final settings = container.read(appSettingsProvider).requireValue;
        expect(settings.cornerStyle.name, 'rounded');
        expect(settings.density, NavisDensity.comfortable);
        expect(
          settings.colorTuning,
          const ColorTuning(vividness: -3, lightDepth: 1),
        );
        expect(pickerText(tester), edited('Crisp'));
        expect(looks().selectedLookId, isNull);
        expect(find.text('Undo'), findsNothing);
      });

      testWidgets('Undo goes back to the Look that was selected', (
        tester,
      ) async {
        await customThenLook(tester);
        await saveLook(tester, 'Soft');
        expect(pickerText(tester), 'Soft');
        await chooseLook(tester, 'Crisp', keepNotice: true);
        await tester.tap(find.text('Undo'));
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(pickerText(tester), 'Soft');
      });

      testWidgets('a failed Undo says so', (tester) async {
        await customThenLook(tester);
        await chooseLook(tester, 'Crisp', keepNotice: true);
        await tester.runAsync(database.close);
        await tester.tap(find.text('Undo'));
        await tester.pump();
        await settleWrites(tester);
        expect(
          find.text('Could not save your changes. Try again.'),
          findsOneWidget,
        );
        expect(notices.notice?.level, AppNoticeLevel.error);
      });
    });

    testWidgets('changing anything afterwards reads Custom', (tester) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      expect(pickerText(tester), 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      expect(pickerText(tester), edited('Night Out'));
    });

    testWidgets('Discard re-applies the Look it came from after confirming', (
      tester,
    ) async {
      final discard = find.byKey(
        const ValueKey<String>('appearanceLookDiscard'),
      );
      Future<void> openMenu() async {
        await tester.tap(actionsButton);
        await tester.pumpAndSettle();
      }

      await pump(tester);
      await saveLook(tester, 'Night Out');
      final saved = container.read(appSettingsProvider).requireValue;
      // Not edited: nothing to discard.
      await openMenu();
      expect(discard, findsNothing);
      await tester.tapAt(const Offset(5, 295));
      await tester.pumpAndSettle();
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      expect(pickerText(tester), edited('Night Out'));

      // Cancelling keeps the edits.
      await menu(tester, 'Discard');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(pickerText(tester), edited('Night Out'));

      await menu(tester, 'Discard');
      await tester.tap(
        find.byKey(const ValueKey<String>('appearanceLookDiscardConfirm')),
      );
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(pickerText(tester), 'Night Out');
      final after = container.read(appSettingsProvider).requireValue;
      expect(after.cornerStyle, saved.cornerStyle);
      // Stored, not just shown: the selection survives a restart.
      expect(after.selectedAppearanceLookId, looks().looks.single.id);
      await restart(tester);
      expect(pickerText(tester), 'Night Out');
    });

    testWidgets('a long Look name stays on one line with an ellipsis', (
      tester,
    ) async {
      const name = 'RP150 Green Teal Night Variant With A Long Name';
      await pump(tester);
      await saveLook(tester, name);
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      expect(pickerText(tester), edited(name));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(ChoiceChip).last).width, lessThan(390));
    });

    testWidgets('Update saves the current appearance over the Look it came '
        'from', (tester) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      expect(pickerText(tester), edited('Night Out'));

      await menu(tester, 'Update');
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(pickerText(tester), 'Night Out');
      expect(looks().looks.single.snapshot.cornerStyle, 'square');
    });

    group('Custom keeps the Look it came from', () {
      /// Night Out saved, then the corners changed: Night Out*.
      Future<void> editedFromNightOut(WidgetTester tester) async {
        await pump(tester);
        await saveLook(tester, 'Night Out');
        await change(tester, [
          () => database.appSettingsDao.updateCornerStyle('square'),
        ]);
        expect(pickerText(tester), edited('Night Out'));
      }

      Future<void> expectUpdateOffered(WidgetTester tester, String name) async {
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('appearanceLookPill')),
            matching: find.text('$name'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('appearanceLookUpdate')),
          findsOneWidget,
        );
      }

      testWidgets('Update is still offered after leaving and re-entering', (
        tester,
      ) async {
        await editedFromNightOut(tester);
        await reenter(tester);
        expect(pickerText(tester), edited('Night Out'));
        await expectUpdateOffered(tester, 'Night Out');

        await menu(tester, 'Update');
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(pickerText(tester), 'Night Out');
        expect(looks().looks.single.snapshot.cornerStyle, 'square');
      });

      testWidgets('Update is still offered after a restart', (tester) async {
        await editedFromNightOut(tester);
        await restart(tester);
        expect(pickerText(tester), edited('Night Out'));
        await menu(tester, 'Update');
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(pickerText(tester), 'Night Out');
      });

      testWidgets('Rename and Delete act on that Look', (tester) async {
        await editedFromNightOut(tester);
        await menu(tester, 'Rename');
        expect(await submitName(tester, 'Night Drive'), isNull);
        expect(looks().looks.single.name, 'Night Drive');
        expect(pickerText(tester), edited('Night Drive'));
        await expectUpdateOffered(tester, 'Night Drive');

        await menu(tester, 'Delete');
        await tester.tap(
          find.byKey(const ValueKey<String>('appearanceLookDeleteConfirm')),
        );
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(looks().looks, isEmpty);
        expect(pickerText(tester), 'Custom');
      });

      testWidgets('saving as a new Look makes that Look the origin', (
        tester,
      ) async {
        await editedFromNightOut(tester);
        await saveLook(tester, 'Crisp');
        expect(pickerText(tester), 'Crisp');
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
        expect(pickerText(tester), edited('Crisp'));
        await expectUpdateOffered(tester, 'Crisp');
      });

      testWidgets('Undo back to Custom keeps the origin', (tester) async {
        await editedFromNightOut(tester);
        await saveLook(tester, 'Crisp');
        await chooseLook(tester, 'Night Out', keepNotice: true);
        expect(pickerText(tester), 'Night Out');
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
        await chooseLook(tester, 'Crisp', keepNotice: true);
        await tester.tap(find.text('Undo'));
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(pickerText(tester), edited('Night Out'));
        await expectUpdateOffered(tester, 'Night Out');
      });

      testWidgets('a Look that no longer exists is not an origin', (
        tester,
      ) async {
        await editedFromNightOut(tester);
        await tester.runAsync(
          () => database.appSettingsDao.updateAppearanceLooks(
            selectedLookId: 'gone',
            looksJson: '[]',
          ),
        );
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(pickerText(tester), 'Custom');
      });
    });

    testWidgets('Rename keeps the snapshot and validates the name', (
      tester,
    ) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      await saveLook(tester, 'Crisp');
      await chooseLook(tester, 'Night Out');
      final before = looks().looks.first.snapshot;

      await menu(tester, 'Rename');
      expect(await submitName(tester, 'crisp'), 'That name is already in use.');
      expect(await submitName(tester, 'Night Drive'), isNull);
      expect(looks().looks.first.name, 'Night Drive');
      expect(looks().looks.first.snapshot, before);
      expect(pickerText(tester), 'Night Drive');
    });

    testWidgets('Delete asks first and leaves the appearance as it is', (
      tester,
    ) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      await menu(tester, 'Delete');
      expect(find.text('Delete “Night Out”?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(looks().looks, hasLength(1));

      await menu(tester, 'Delete');
      await tester.tap(
        find.byKey(const ValueKey<String>('appearanceLookDeleteConfirm')),
      );
      await tester.pump();
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(looks().looks, isEmpty);
      expect(pickerText(tester), 'Custom');
      expect(
        find.text('Save and switch your whole appearance.'),
        findsOneWidget,
      );
    });
  });

  group('on the Appearance screen', () {
    testWidgets('sits at the top, above Theme Mode', (tester) async {
      await pump(tester, screen: true);
      // The band's tab strip repeats each label: the row's text is the last.
      double top(String text) => tester.getTopLeft(find.text(text).last).dy;
      expect(top('Looks'), lessThan(top('Theme Mode')));
      expect(find.byType(AppearanceLooksOption), findsOneWidget);
    });

    testWidgets('shows its New tag and clears it through the seen mechanism', (
      tester,
    ) async {
      await pump(
        tester,
        screen: true,
        highlights: <SetupHighlight>{SetupHighlight.appearanceLooks},
      );
      final tag = find.descendant(
        of: find
            .ancestor(of: find.text('Looks'), matching: find.byType(Row))
            .first,
        matching: find.byType(NewFeatureTag),
      );
      expect(tag, findsOneWidget);
      expect(seen, <SetupHighlight>[SetupHighlight.appearanceLooks]);
    });

    testWidgets('has no tag when nothing is pending', (tester) async {
      await pump(tester, screen: true);
      expect(find.byType(NewFeatureTag), findsNothing);
      expect(seen, isEmpty);
    });
  });

  group('Looks row layout', () {
    final chips = find.byKey(const ValueKey<String>('appearanceLookChips'));
    final saveNew = find.byKey(const ValueKey<String>('appearanceLookSaveNew'));
    final dots = find.byKey(const ValueKey<String>('appearanceLookActions'));

    testWidgets('the chips wrap alone; Save and the dots sit in a row below', (
      tester,
    ) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      // The chips are the Wrap's only children.
      expect(
        find.descendant(of: chips, matching: find.byType(ChoiceChip)),
        findsNWidgets(5),
      );
      expect(find.descendant(of: chips, matching: saveNew), findsNothing);
      expect(find.descendant(of: chips, matching: dots), findsNothing);
      // Below the chips: Save at the start, the dots at the end, one row.
      expect(
        tester.getTopLeft(saveNew).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(chips).dy),
      );
      expect(
        tester.getCenter(saveNew).dy,
        closeTo(tester.getCenter(dots).dy, 1),
      );
      expect(
        tester.getTopLeft(saveNew).dx,
        lessThan(tester.getTopLeft(dots).dx),
      );
      expect(
        tester.getTopLeft(saveNew).dx,
        closeTo(tester.getTopLeft(chips).dx, 1),
      );
      final section = tester.getTopRight(find.byType(AppearanceChoiceSection));
      expect(tester.getTopRight(dots).dx, closeTo(section.dx, 24));
      expect(tester.getTopRight(dots).dx, greaterThan(300));
    });

    testWidgets('no dots while no saved or edited Look exists', (tester) async {
      await pump(tester);
      expect(saveNew, findsOneWidget);
      expect(dots, findsNothing);
      // A chosen starter is built in: still nothing to manage.
      await chooseLook(tester, 'Paper');
      expect(dots, findsNothing);
    });
  });

  group('Look pill', () {
    final bar = find.byKey(const ValueKey<String>('appearanceLookPill'));
    final saveToLook = find.byKey(
      const ValueKey<String>('appearanceLookUpdate'),
    );
    final saveAsNew = find.byKey(
      const ValueKey<String>('appearanceLookSaveNew'),
    );
    final revert = find.byKey(const ValueKey<String>('appearanceLookDiscard'));
    final pillMenu = find.byKey(
      const ValueKey<String>('appearanceLookPillActions'),
    );

    Future<void> applyLook(WidgetTester tester, String id) async {
      var done = false;
      final applying = container
          .read(appearanceLooksControllerProvider.notifier)
          .apply(id)
          .whenComplete(() => done = true);
      for (var i = 0; i < 20 && !done; i++) {
        await settleWrites(tester);
      }
      await applying;
      await tester.pumpAndSettle();
    }

    for (final (page, size) in <(AppearancePage, Size)>[
      (AppearancePage.layout, const Size(390, 1500)),
      (AppearancePage.shape, const Size(390, 1500)),
      (AppearancePage.layout, const Size(1280, 1500)),
      (AppearancePage.shape, const Size(1280, 1500)),
    ]) {
      testWidgets(
        'a custom Look edited on ${page.name} at ${size.width.toInt()} '
        'dp shows the pill and Save writes it',
        (tester) async {
          await pump(tester, screen: true, page: page, size: size);
          // Custom: its own pill, Save as New Look only.
          expect(bar, findsOneWidget);
          expect(saveToLook, findsNothing);
          await saveLook(tester, 'Night Out');
          expect(bar, findsNothing);
          await change(tester, [
            () => database.appSettingsDao.updateDensity(NavisDensity.compact),
          ]);
          expect(bar, findsOneWidget);
          expect(
            find.descendant(of: bar, matching: find.text('Night Out')),
            findsOneWidget,
          );
          expect(saveToLook, findsOneWidget);
          expect(pillMenu, findsOneWidget);
          expect(revert, findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(saveToLook);
          await settleWrites(tester);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 4));
          expect(looks().looks.single.snapshot.density, 'compact');
          expect(bar, findsNothing);
          // The pill is gone, but the Save still says where it went.
          expect(find.text('Saved to Night Out'), findsOneWidget);
        },
      );
    }

    // The pill hugs its content, centred on the page, whatever the text size.
    for (final (size, scale) in <(Size, double)>[
      (const Size(360, 700), 1),
      (const Size(360, 700), 2),
      (const Size(390, 844), 1),
      (const Size(1280, 900), 1),
      (const Size(1280, 900), 2),
    ]) {
      testWidgets(
        'the Custom pill is centred and fits at ${size.width.toInt()} dp, '
        'text x$scale',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pump(
            tester,
            screen: true,
            page: AppearancePage.layout,
            size: size,
          );
          expect(bar, findsOneWidget);
          final rect = tester.getRect(bar);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(rect.center.dx, closeTo(size.width / 2, 2));
          if (scale == 1) expect(rect.height, closeTo(44, 1));
          // Custom has no Look to go back to or save over: Save only.
          expect(revert, findsNothing);
          expect(pillMenu, findsNothing);
          expect(
            find.descendant(of: bar, matching: find.text('Save')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('a saved Look reads X, Save, ⋮ in one 44 dp row', (
      tester,
    ) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.layout,
        size: const Size(390, 844),
      );
      await saveLook(tester, 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateDensity(NavisDensity.compact),
      ]);
      final rect = tester.getRect(bar);
      expect(rect.height, closeTo(44, 1));
      final label = tester.getRect(
        find.descendant(of: bar, matching: find.text('Night Out')),
      );
      expect(label.left, lessThan(rect.left + 40));
      expect(
        find.descendant(of: bar, matching: find.text('Unsaved')),
        findsOneWidget,
      );
      final buttons = <Finder>[revert, saveToLook, pillMenu];
      final xs = [for (final b in buttons) tester.getCenter(b).dx];
      expect(xs[0], lessThan(xs[1]));
      expect(xs[1], lessThan(xs[2]));
      final ys = [for (final b in buttons) tester.getCenter(b).dy];
      expect(ys.every((y) => (y - ys.first).abs() < 1), isTrue);

      // The menu holds Save as New Look…, prefilled with the next free name.
      await tester.tap(pillMenu);
      await tester.pumpAndSettle();
      expect(find.text('Save as New Look…'), findsOneWidget);
      await tester.tap(saveAsNew);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, 'Night Out 2');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('a saved Look pill fits at 360 dp and text x2', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(
        tester,
        screen: true,
        page: AppearancePage.layout,
        size: const Size(360, 800),
      );
      await saveLook(tester, 'Night Out With A Long Name');
      await change(tester, [
        () => database.appSettingsDao.updateDensity(NavisDensity.compact),
      ]);
      expect(revert, findsOneWidget);
      expect(saveToLook, findsOneWidget);
      expect(pillMenu, findsOneWidget);
      expect(tester.getRect(bar).right, lessThanOrEqualTo(360));
      expect(tester.takeException(), isNull);
    });

    // Narrow windows and large text first drop "Unsaved", then turn Save into
    // a check icon; the name keeps at least 56 dp (or all of it, if shorter).
    for (final width in <double>[320, 360]) {
      for (final scale in <double>[1, 1.5, 2]) {
        for (final kind in <String>['saved', 'starter', 'custom']) {
          testWidgets('the $kind pill keeps its name at ${width.toInt()} dp, '
              'text x$scale', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await pump(
              tester,
              screen: true,
              page: AppearancePage.layout,
              size: Size(width, 800),
            );
            final name = switch (kind) {
              'saved' => 'Night Out With A Long Name',
              'starter' => 'Paper',
              _ => 'Custom',
            };
            if (kind == 'saved') await saveLook(tester, name);
            if (kind == 'starter') await applyLook(tester, 'starter.paper');
            await change(tester, [
              () => database.appSettingsDao.updateDensity(NavisDensity.compact),
            ]);
            expect(bar, findsOneWidget);
            final text = find.descendant(of: bar, matching: find.text(name));
            final paragraph = tester.renderObject<RenderParagraph>(text);
            expect(paragraph.size.width, greaterThan(0));
            expect(
              paragraph.size.width >= 56 || !paragraph.didExceedMaxLines,
              isTrue,
              reason: 'name is ${paragraph.size.width} dp wide',
            );
            final rect = tester.getRect(bar);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width));
            // Save stays one tap away, as a label or an icon.
            expect(kind == 'saved' ? saveToLook : saveAsNew, findsOneWidget);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('the pill drops Unsaved, then labels Save as an icon, as '
        'the room shrinks', (tester) async {
      Future<void> at(double width, double scale) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: Size(width, 800),
        );
        await saveLook(tester, 'Night Out With A Long Name');
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
      }

      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final unsaved = find.descendant(of: bar, matching: find.text('Unsaved'));
      final label = find.descendant(of: bar, matching: find.text('Save'));
      await at(390, 1);
      expect(unsaved, findsOneWidget);
      expect(label, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await at(320, 2);
      expect(unsaved, findsNothing);
      expect(label, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await at(320, 3);
      expect(unsaved, findsNothing);
      expect(label, findsNothing);
      expect(
        find.descendant(of: saveToLook, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      expect(find.byTooltip('Save'), findsOneWidget);
    });

    testWidgets('every save says where it went: starter copy, Custom and the '
        'menu', (tester) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.layout,
        size: const Size(390, 844),
      );
      Future<void> edit(NavisDensity density) => change(tester, [
        () => database.appSettingsDao.updateDensity(density),
      ]);
      // Custom: the pill's only button.
      await edit(NavisDensity.compact);
      await tester.tap(saveAsNew);
      await tester.pumpAndSettle();
      expect(await submitName(tester, 'Mine', keepNotice: true), isNull);
      expect(find.text('Saved as Mine'), findsOneWidget);
      notices.dismiss();
      await tester.pumpAndSettle();
      // A starter's Save is a named copy.
      await applyLook(tester, 'starter.paper');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      await tester.tap(saveAsNew);
      await tester.pumpAndSettle();
      expect(await submitName(tester, 'Paper 2', keepNotice: true), isNull);
      expect(find.text('Saved as Paper 2'), findsOneWidget);
      notices.dismiss();
      await tester.pumpAndSettle();
      // A saved Look's ⋮ saves a new one.
      await edit(NavisDensity.compact);
      await tester.tap(pillMenu);
      await tester.pumpAndSettle();
      await tester.tap(saveAsNew);
      await tester.pumpAndSettle();
      expect(await submitName(tester, 'Third', keepNotice: true), isNull);
      expect(find.text('Saved as Third'), findsOneWidget);
      notices.dismiss();
      await tester.pumpAndSettle();
    });

    testWidgets('Discard asks "Discard changes?" before going back', (
      tester,
    ) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.layout,
        size: const Size(390, 844),
      );
      await saveLook(tester, 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateDensity(NavisDensity.compact),
      ]);
      await tester.tap(revert);
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
    });

    testWidgets('a starter edited outside the keys it carries shows the pill '
        'without Save over a Look; Save as New works', (tester) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.shape,
        size: const Size(390, 1500),
      );
      await applyLook(tester, 'starter.paper');
      expect(bar, findsNothing);
      await change(tester, [
        () => database.appSettingsDao.updateCoverArtShape('circle'),
      ]);
      expect(bar, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.text('Paper')),
        findsOneWidget,
      );
      expect(saveToLook, findsNothing);
      expect(revert, findsOneWidget);

      await tester.tap(saveAsNew);
      await tester.pumpAndSettle();
      expect(await submitName(tester, 'My Paper'), isNull);
      expect(looks().looks.single.name, 'My Paper');
      expect(looks().looks.single.snapshot.coverArtShape, 'circle');
      expect(looks().selectedLookId, looks().looks.single.id);
      expect(bar, findsNothing);
    });

    testWidgets('Discard restores a key the Look does not carry and hides the '
        'bar', (tester) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.shape,
        size: const Size(390, 1500),
      );
      await applyLook(tester, 'starter.paper');
      final original = container
          .read(appSettingsProvider)
          .requireValue
          .coverArtShape;
      await change(tester, [
        () => database.appSettingsDao.updateCoverArtShape(
          original == 'circle' ? 'square' : 'circle',
        ),
      ]);
      expect(bar, findsOneWidget);

      await tester.tap(revert);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('appearanceLookDiscardConfirm')),
      );
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(
        container.read(appSettingsProvider).requireValue.coverArtShape,
        original,
      );
      expect(bar, findsNothing);
    });

    testWidgets('editing back to the Look hides the bar', (tester) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.layout,
        size: const Size(390, 1500),
      );
      await saveLook(tester, 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateDensity(NavisDensity.compact),
      ]);
      expect(bar, findsOneWidget);
      await change(tester, [
        () => database.appSettingsDao.updateDensity(NavisDensity.comfortable),
      ]);
      expect(bar, findsNothing);
    });

    testWidgets(
      'a deleted Look leaves the Custom bar, with nothing to save to',
      (tester) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 1500),
        );
        await saveLook(tester, 'Night Out');
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
        expect(bar, findsOneWidget);
        var done = false;
        final deleting = container
            .read(appearanceLooksControllerProvider.notifier)
            .delete(looks().looks.single.id)
            .whenComplete(() => done = true);
        for (var i = 0; i < 20 && !done; i++) {
          await settleWrites(tester);
        }
        await deleting;
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: bar, matching: find.text('Custom')),
          findsOne,
        );
        expect(saveToLook, findsNothing);
      },
    );

    testWidgets('Discard restores the Look after confirming', (tester) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.layout,
        size: const Size(390, 1500),
      );
      await saveLook(tester, 'Night Out');
      await change(tester, [
        () => database.appSettingsDao.updateDensity(NavisDensity.compact),
      ]);
      await tester.tap(revert);
      await tester.pumpAndSettle();
      // Cancelling keeps the edits.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      await tester.tap(revert);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('appearanceLookDiscardConfirm')),
      );
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(
        container.read(appSettingsProvider).requireValue.density,
        NavisDensity.comfortable,
      );
      expect(bar, findsNothing);
    });

    testWidgets('the pill survives a restart', (tester) async {
      await pump(
        tester,
        screen: true,
        page: AppearancePage.shape,
        size: const Size(390, 1500),
      );
      await applyLook(tester, 'starter.paper');
      await change(tester, [
        () => database.appSettingsDao.updateCoverArtShape('circle'),
      ]);
      expect(bar, findsOneWidget);
      await restart(tester, screen: true, page: AppearancePage.shape);
      expect(bar, findsOneWidget);
      expect(looks().originLookId, 'starter.paper');
      expect(looks().selectedLookId, isNull);
    });

    group('Save from any state', () {
      final customStatus = find.text('Custom');
      final nameField = find.byKey(
        const ValueKey<String>('appearanceLookNameInput'),
      );

      Future<void> confirmDialog(WidgetTester tester) async {
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.widgetWithText(FilledButton, 'Save'),
          ),
        );
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();
        notices.dismiss();
        await tester.pumpAndSettle();
      }

      Future<void> seedLookNamed(WidgetTester tester, String name) async {
        await saveLook(tester, name);
        await applyLook(tester, 'starter.navis');
      }

      testWidgets('an edited starter offers Save: a prefilled name saves a '
          'copy, selects it and drops the bar', (tester) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 844),
        );
        await applyLook(tester, 'starter.paper');
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
        expect(
          find.descendant(of: bar, matching: find.text('Paper')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bar, matching: find.text('Save')),
          findsOneWidget,
        );
        expect(saveToLook, findsNothing);
        expect(revert, findsOneWidget);

        await tester.tap(saveAsNew);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(nameField).controller!.text, 'Paper 2');
        await confirmDialog(tester);

        final saved = looks().looks.single;
        expect(saved.name, 'Paper 2');
        expect(saved.snapshot.density, 'compact');
        expect(looks().selectedLookId, saved.id);
        expect(bar, findsNothing);

        await restart(tester, screen: true, page: AppearancePage.layout);
        expect(looks().selectedLookId, saved.id);
        expect(bar, findsNothing);
      });

      testWidgets('the suggested name skips names already taken', (
        tester,
      ) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 844),
        );
        await seedLookNamed(tester, 'paper 2');
        await applyLook(tester, 'starter.paper');
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
        await tester.tap(saveAsNew);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(nameField).controller!.text, 'Paper 3');
        // A starter's own name stays reserved.
        await tester.enterText(nameField, 'Paper');
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.widgetWithText(FilledButton, 'Save'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('That name is reserved. Choose another name.'),
          findsOneWidget,
        );
        expect(looks().looks, hasLength(1));
      });

      for (final page in AppearancePage.values) {
        testWidgets('Custom shows the pill on ${page.name}; Save as New Look '
            'saves and selects it', (tester) async {
          await pump(
            tester,
            screen: true,
            page: page,
            size: const Size(390, 844),
          );
          await change(tester, [
            () => database.appSettingsDao.updateDensity(NavisDensity.compact),
          ]);
          expect(looks().originLookId, isNull);
          expect(bar, findsOneWidget);
          expect(find.descendant(of: bar, matching: customStatus), findsOne);
          expect(saveToLook, findsNothing);
          expect(revert, findsNothing);
          // The one Save as New Look on the page is the bar's.
          expect(saveAsNew, findsOneWidget);
          expect(find.descendant(of: bar, matching: saveAsNew), findsOne);

          await tester.tap(saveAsNew);
          await tester.pumpAndSettle();
          expect(await submitName(tester, 'Mine'), isNull);
          expect(looks().looks.single.name, 'Mine');
          expect(looks().looks.single.snapshot.density, 'compact');
          expect(looks().selectedLookId, looks().looks.single.id);
          expect(bar, findsNothing);
        });
      }

      testWidgets('the pill does not cost a short phone its preview band', (
        tester,
      ) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(360, 660),
        );
        expect(bar, findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('sectionIndicator0')),
          findsOneWidget,
        );
      });

      testWidgets('Custom pill goes when the values match a Look again', (
        tester,
      ) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 844),
        );
        expect(bar, findsOneWidget);
        await applyLook(tester, 'starter.navis');
        expect(bar, findsNothing);
      });

      testWidgets('an Auto-owned field alone never raises the bar', (
        tester,
      ) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 844),
        );
        await saveLook(tester, 'Night Out');
        await change(tester, [
          () => database.appSettingsDao.updateAutoLooks(enabled: true),
          () => database.appSettingsDao.updateThemeMode('system'),
        ]);
        expect(looks().selectedLookId, looks().looks.single.id);
        expect(bar, findsNothing);
      });

      testWidgets('Undo after applying a Look brings the Custom bar back', (
        tester,
      ) async {
        await pump(tester, screen: true, size: const Size(390, 844));
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is ChoiceChip && chipLabel(w) == 'Paper',
          ),
        );
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(bar, findsNothing);
        await tester.tap(find.text('Undo'));
        await tester.pump();
        await settleWrites(tester);
        await tester.pumpAndSettle();
        expect(find.descendant(of: bar, matching: customStatus), findsOne);
      });

      // [column]: the preview column's width in two-pane Settings, where the
      // pill belongs to the options column beside it.
      for (final (page, size, column) in <(AppearancePage, Size, double?)>[
        for (final page
            in AppearancePage.values) ...<(AppearancePage, Size, double?)>[
          (page, const Size(390, 844), null),
          (page, const Size(1280, 800), null),
          (page, const Size(1280, 800), 360),
        ],
      ]) {
        testWidgets('the pill floats and the last row scrolls clear of it: '
            '${page.name} at ${size.width.toInt()} dp'
            '${column == null ? '' : ' beside the preview'}', (tester) async {
          await pump(
            tester,
            screen: true,
            page: page,
            size: size,
            previewColumn: column,
          );
          await saveLook(tester, 'Night Out');
          await change(tester, [
            () => database.appSettingsDao.updateDensity(NavisDensity.compact),
          ]);
          expect(bar, findsOneWidget);
          if (column != null) {
            // The options column is the page measure wide, the preview and
            // its gap after it; the pill sits centred in the options.
            final pill = tester.getRect(bar);
            expect(pill.left, greaterThanOrEqualTo(0));
            expect(pill.right, lessThanOrEqualTo(kSettingsPageMeasure));
            expect(pill.center.dx, closeTo(kSettingsPageMeasure / 2, 2));
          }
          final scrollable = find.byType(CustomScrollView).first;
          // The pill takes no layout height: the page fills its whole box.
          expect(
            tester.getRect(scrollable).bottom,
            greaterThan(tester.getRect(bar).top),
          );
          await tester.drag(scrollable, const Offset(0, -20000));
          await tester.pumpAndSettle();
          final rect = tester.getRect(bar);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(size.height));
          // The last section ends above the pill.
          final sections = find
              .descendant(
                of: scrollable,
                matching: find.byType(SliverToBoxAdapter),
              )
              .evaluate()
              .toList();
          final last = find.descendant(
            of: find.byWidget(sections[sections.length - 2].widget),
            matching: find.byType(Column),
          );
          expect(
            tester.getRect(last.first).bottom,
            lessThanOrEqualTo(rect.top + 1),
          );
          expect(tester.takeException(), isNull);
        });
      }
    });

    testWidgets(
      'on Colors the pill replaces the Save button beside the chips',
      (tester) async {
        await pump(tester, screen: true);
        await saveLook(tester, 'Night Out');
        // The clean row's own Save Current as New Look.
        expect(saveAsNew, findsOneWidget);
        expect(bar, findsNothing);
        await change(tester, [
          () => database.appSettingsDao.updateDensity(NavisDensity.compact),
        ]);
        expect(bar, findsOneWidget);
        // The row's button is gone: Save as New Look… is in the pill's ⋮.
        expect(saveAsNew, findsNothing);
        expect(find.descendant(of: bar, matching: pillMenu), findsOneWidget);
        expect(saveToLook, findsOneWidget);
      },
    );

    group('Now Playing keys', () {
      final writes = <String, (String, Future<void> Function())>{
        'nowPlayingLayout': (
          'classic',
          () => database.appSettingsDao.updateNowPlayingLayout('classic'),
        ),
        'nowPlayingTitleAlign': (
          'start',
          () => database.appSettingsDao.updateNowPlayingTitleAlign('start'),
        ),
        'lyricsModeStyle': (
          'immersive',
          () => database.appSettingsDao.updateLyricsModeStyle('immersive'),
        ),
      };

      for (final entry in writes.entries) {
        testWidgets('editing ${entry.key} marks a starter and a saved Look '
            'modified; Save keeps it', (tester) async {
          await pump(
            tester,
            screen: true,
            page: AppearancePage.layout,
            size: const Size(390, 844),
          );
          await applyLook(tester, 'starter.paper');
          expect(bar, findsNothing);
          await change(tester, [entry.value.$2]);
          expect(
            find.descendant(of: bar, matching: find.text('Paper')),
            findsOneWidget,
          );
          expect(saveToLook, findsNothing);
          await tester.tap(revert);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey<String>('appearanceLookDiscardConfirm')),
          );
          await settleWrites(tester);
          await tester.pumpAndSettle();
          expect(bar, findsNothing, reason: 'Discard puts the old value back');

          await saveLook(tester, 'Night Out');
          await change(tester, [entry.value.$2]);
          expect(
            find.descendant(of: bar, matching: find.text('Night Out')),
            findsOneWidget,
          );
          await tester.tap(saveToLook);
          await settleWrites(tester);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 4));
          expect(bar, findsNothing);
          expect(
            looks().looks.single.snapshot.toJson()[entry.key],
            entry.value.$1,
          );
        });
      }

      testWidgets('a saved Look round-trips the keys through apply and a '
          'restart; a starter leaves them alone', (tester) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 844),
        );
        await change(tester, [for (final write in writes.values) write.$2]);
        await saveLook(tester, 'Mine');
        final mine = looks().looks.single;
        expect(mine.snapshot.nowPlayingLayout, 'classic');
        expect(mine.snapshot.nowPlayingTitleAlign, 'start');
        expect(mine.snapshot.lyricsModeStyle, 'immersive');

        // A starter changes the look, not the Now Playing keys.
        await applyLook(tester, 'starter.paper');
        var stored = (await tester.runAsync(
          () => container.read(settingsRepositoryProvider).getSettings(),
        ))!;
        expect(stored.nowPlayingLayout, 'classic');
        expect(stored.nowPlayingTitleAlign, 'start');
        expect(stored.lyricsModeStyle, 'immersive');
        expect(looks().selectedLookId, 'starter.paper');

        // Edit all three away, then apply Mine: they come back.
        await change(tester, [
          () => database.appSettingsDao.updateNowPlayingLayout('upNext'),
          () => database.appSettingsDao.updateNowPlayingTitleAlign('center'),
          () => database.appSettingsDao.updateLyricsModeStyle('coverStays'),
        ]);
        expect(bar, findsOneWidget);
        await applyLook(tester, mine.id);
        stored = (await tester.runAsync(
          () => container.read(settingsRepositoryProvider).getSettings(),
        ))!;
        expect(stored.nowPlayingLayout, 'classic');
        expect(stored.nowPlayingTitleAlign, 'start');
        expect(stored.lyricsModeStyle, 'immersive');
        expect(looks().selectedLookId, mine.id);
        expect(bar, findsNothing);

        await restart(tester, screen: true, page: AppearancePage.layout);
        expect(looks().selectedLookId, mine.id);
        expect(bar, findsNothing);
        await change(tester, [
          () => database.appSettingsDao.updateNowPlayingLayout('upNext'),
        ]);
        expect(
          find.descendant(of: bar, matching: find.text('Mine')),
          findsOneWidget,
        );
      });
    });

    group('fresh install', () {
      testWidgets('shows no Custom bar until something is edited', (
        tester,
      ) async {
        await pump(
          tester,
          screen: true,
          page: AppearancePage.layout,
          size: const Size(390, 844),
          freshInstall: true,
        );
        expect(bar, findsNothing);
        await restart(tester, screen: true, page: AppearancePage.layout);
        expect(bar, findsNothing);

        await change(tester, [
          () => database.appSettingsDao.updateNowPlayingLayout('classic'),
        ]);
        expect(
          find.descendant(of: bar, matching: find.text('Custom')),
          findsOneWidget,
        );
        // Back to the install values: nothing to save any more.
        await change(tester, [
          () => database.appSettingsDao.updateNowPlayingLayout('coverFirst'),
        ]);
        expect(bar, findsNothing);
      });
    });
  });

  test('every failure has words, for Looks and for presets', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final failure in PresetFailure.values) {
      expect(presetFailureMessage(l10n, failure), isNotEmpty);
      expect(presetFailureMessage(l10n, failure, look: true), isNotEmpty);
    }
    expect(
      presetFailureMessage(l10n, PresetFailure.notFound, look: true),
      'That Look no longer exists.',
    );
    expect(
      presetFailureMessage(l10n, PresetFailure.notFound),
      'That preset no longer exists.',
    );
  });

  group('the chosen Look', () {
    Future<String> deleteLabel(WidgetTester tester) async {
      await tester.tap(actionsButton);
      await tester.pumpAndSettle();
      final item = find.byKey(const ValueKey<String>('appearanceLookDelete'));
      final text = tester
          .widget<Text>(
            find.descendant(of: item, matching: find.byType(Text)).first,
          )
          .data!;
      await tester.tapAt(const Offset(5, 395));
      await tester.pumpAndSettle();
      return text;
    }

    String? selectedName() => looks().looks
        .where((look) => look.id == looks().selectedLookId)
        .firstOrNull
        ?.name;

    testWidgets('is what the menu acts on, even when Looks hold the same '
        'appearance', (tester) async {
      await pump(tester);
      await saveLook(tester, 'Same A');
      await saveLook(tester, 'Same B');
      await saveLook(tester, 'Same C');
      for (final name in ['Same B', 'Same A', 'Same C']) {
        await chooseLook(tester, name);
        expect(selectedName(), name);
        expect(pickerText(tester), name);
        expect(await deleteLabel(tester), 'Delete “$name”');
      }
    });

    testWidgets('a new save is selected, and distinct Looks stay distinct', (
      tester,
    ) async {
      await pump(tester);
      await saveLook(tester, 'One');
      await change(tester, [
        () => database.appSettingsDao.updateThemeMode('light'),
      ]);
      await saveLook(tester, 'Two');
      expect(selectedName(), 'Two');
      await chooseLook(tester, 'One');
      expect(await deleteLabel(tester), 'Delete “One”');
      await chooseLook(tester, 'Two');
      expect(await deleteLabel(tester), 'Delete “Two”');
    });

    testWidgets('Undo returns to the Look chosen before', (tester) async {
      await pump(tester);
      await saveLook(tester, 'Same A');
      await saveLook(tester, 'Same B');
      await chooseLook(tester, 'Same B');
      await change(tester, [
        () => database.appSettingsDao.updateThemeMode('light'),
      ]);
      await saveLook(tester, 'Bright');
      await chooseLook(tester, 'Same B');
      await chooseLook(tester, 'Bright', keepNotice: true);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(selectedName(), 'Same B');
    });
  });

  group('starter Looks', () {
    /// A saved Look that shares a starter's name, as an older build could.
    Future<void> seedLegacyPaper() =>
        database.appSettingsDao.updateAppearanceLooks(
          selectedLookId: null,
          looksJson: jsonEncode([
            const AppearanceLook(
              id: 'legacy-paper',
              name: 'Paper',
              snapshot: AppearanceSnapshot(cornerStyle: 'square'),
            ).toJson(),
          ]),
        );

    testWidgets('the four come before the saved Looks', (tester) async {
      await pump(tester);
      await saveLook(tester, 'Night Out');
      expect(chipNames(tester), <String>[
        'Navis',
        'Paper',
        'Cinema',
        'Evening',
        'Night Out',
      ]);
    });

    testWidgets('choosing one applies it and offers Undo', (tester) async {
      await pump(tester);
      await chooseLook(tester, 'Paper', keepNotice: true);
      final settings = container.read(appSettingsProvider).requireValue;
      expect(settings.themeMode, 'light');
      expect(settings.colorStyle, 'pastel');
      expect(settings.cornerStyle.name, 'soft');
      expect(settings.flatSurfaces, isTrue);
      expect(looks().selectedLookId, 'starter.paper');
      expect(pickerText(tester), 'Paper');
      expect(find.text('Applied Paper'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pump();
      await settleWrites(tester);
      await tester.pumpAndSettle();
      final back = container.read(appSettingsProvider).requireValue;
      expect(back.themeMode, 'dark');
      expect(back.colorStyle, 'pastel');
      expect(pickerText(tester), 'Custom');
    });

    testWidgets('a starter has no menu and no Save over a Look, only Discard', (
      tester,
    ) async {
      await pump(tester);
      await chooseLook(tester, 'Paper');
      // Chosen and unchanged: nothing to offer.
      expect(actionsButton, findsNothing);

      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      expect(pickerText(tester), edited('Paper'));
      // Built in: nothing to rename, delete or update.
      expect(actionsButton, findsNothing);
      for (final action in <String>['Update', 'Rename', 'Delete']) {
        expect(
          find.byKey(ValueKey<String>('appearanceLook$action')),
          findsNothing,
          reason: action,
        );
      }
      expect(
        find.byKey(const ValueKey<String>('appearanceLookDiscard')),
        findsOneWidget,
      );
    });

    testWidgets('edited reads "Paper*" and Discard re-applies it', (
      tester,
    ) async {
      await pump(tester);
      await chooseLook(tester, 'Paper');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      expect(pickerText(tester), 'Paper*');
      expect(looks().selectedLookId, isNull);
      expect(looks().originLookId, 'starter.paper');

      await menu(tester, 'Discard');
      await tester.tap(
        find.byKey(const ValueKey<String>('appearanceLookDiscardConfirm')),
      );
      await settleWrites(tester);
      await tester.pumpAndSettle();
      expect(pickerText(tester), 'Paper');
      expect(
        container.read(appSettingsProvider).requireValue.cornerStyle.name,
        'soft',
      );
    });

    testWidgets('Save Current as New Look still works from a starter', (
      tester,
    ) async {
      await pump(tester);
      await chooseLook(tester, 'Paper');
      await change(tester, [
        () => database.appSettingsDao.updateCornerStyle('square'),
      ]);
      await menu(tester, 'SaveNew');
      expect(await submitName(tester, 'My Paper'), isNull);
      expect(looks().looks.single.name, 'My Paper');
      expect(pickerText(tester), 'My Paper');
    });

    testWidgets('a starter reads as one even beside a saved Look of its name', (
      tester,
    ) async {
      await pump(tester, seed: seedLegacyPaper);
      final handle = tester.ensureSemantics();
      expect(chipNames(tester).where((n) => n == 'Paper'), hasLength(2));
      final starter = tester.getSemantics(chip('starter.paper'));
      final saved = tester.getSemantics(chip('legacy-paper'));
      expect(starter.label, contains('Paper, starter Look'));
      expect(saved.label, 'Paper');
      expect(starter.flagsCollection.isSelected, Tristate.isFalse);

      await chooseLook(tester, 'Navis');
      final selected = tester.getSemantics(chip('starter.navis'));
      expect(selected.label, contains('Navis, starter Look'));
      expect(selected.flagsCollection.isSelected, Tristate.isTrue);
      // The current Look is not announced as unavailable.
      expect(selected.flagsCollection.isEnabled, Tristate.isTrue);
      handle.dispose();
    });

    testWidgets('the dots show each starter in its own colours', (
      tester,
    ) async {
      await pump(tester);
      Color surface(String id) =>
          ((tester
                              .widget<DecoratedBox>(
                                find.descendant(
                                  of: chip(id),
                                  matching: find.byWidgetPredicate(
                                    (w) =>
                                        w is DecoratedBox &&
                                        (w.decoration as BoxDecoration)
                                                .gradient !=
                                            null,
                                  ),
                                ),
                              )
                              .decoration
                          as BoxDecoration)
                      .gradient!
                  as LinearGradient)
              .colors
              .first;
      // OLED black, light paper, dark cinema: three different pages.
      expect(surface('starter.navis').computeLuminance(), 0);
      expect(surface('starter.paper').computeLuminance(), greaterThan(0.5));
      expect(
        surface('starter.cinema').computeLuminance(),
        inExclusiveRange(0, 0.2),
      );
    });

    group('layout', () {
      Future<void> fit(WidgetTester tester, double width) async {
        tester.view.physicalSize = Size(width, 1500);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> withLongLook() =>
          database.appSettingsDao.updateAppearanceLooks(
            selectedLookId: null,
            looksJson: jsonEncode([
              const AppearanceLook(
                id: 'long',
                name: 'RP150 Green Teal Night Variant With A Long Name',
                snapshot: AppearanceSnapshot(cornerStyle: 'square'),
              ).toJson(),
            ]),
          );

      for (final width in <double>[320, 390, 768, 1280]) {
        testWidgets('the Colors page fits at ${width.toInt()} dp, text 2x', (
          tester,
        ) async {
          await pump(tester, screen: true, seed: withLongLook);
          await fit(tester, width);
          expect(find.byType(ChoiceChip), findsNWidgets(5));
        });
      }

      for (final (name, build) in <(String, ThemeData Function())>[
        ('light', () => buildLightTheme(resolveColorSchemeSeedColor(null))),
        ('dark', () => buildDarkTheme(resolveColorSchemeSeedColor(null))),
        ('OLED', () => buildOledTheme(resolveColorSchemeSeedColor(null))),
      ]) {
        testWidgets('the row fits in the $name theme at 320 dp, text 2x', (
          tester,
        ) async {
          buildTheme = build;
          await pump(tester, seed: withLongLook);
          await fit(tester, 320);
          expect(find.byType(ChoiceChip), findsNWidgets(5));
        });
      }
    });
  });
}
