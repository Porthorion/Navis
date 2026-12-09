import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

import 'package:navis/src/theme/navis_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final seenOptions = <SetupHighlight>[];
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    seenOptions.clear();
  });

  void tallView(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<ProviderContainer> pumpInterface(
    WidgetTester tester, {
    AdaptiveContext? adaptiveContext,
    TextScaler textScaler = TextScaler.noScaling,
    List<String>? homeSectionOrder,
    Set<SetupHighlight> highlights = const <SetupHighlight>{},
    bool focusLibraryPages = false,
    bool showGenresPage = true,
    bool showArtistsPage = true,
    bool showRadioPage = true,
  }) async {
    final database = createTestDatabase();
    await tester.runAsync(database.appSettingsDao.getSettings);
    final settings = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: homeSectionOrder,
      showGenresPage: showGenresPage,
      showArtistsPage: showArtistsPage,
      showRadioPage: showRadioPage,
    );
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
          pendingSetupHighlightsProvider.overrideWithValue(highlights),
          setupHighlightsServiceProvider.overrideWith(
            (ref) => SetupHighlightsService(() async {}, () async {}, (
              option,
            ) async {
              seenOptions.add(option);
            }),
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    final screen = InterfaceSettingsScreen(
      focus: focusLibraryPages ? SettingsSearchItem.libraryPages : null,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: testTheme(buildLightTheme(defaultColorSchemeSeedColor)),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          ),
          home: adaptiveContext == null
              ? screen
              : AdaptiveContextScope(
                  adaptiveContext: adaptiveContext,
                  child: screen,
                ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    return container;
  }

  testWidgets('no section is a dropdown: every control is visible untapped', (
    tester,
  ) async {
    tallView(tester);
    await pumpInterface(tester);
    expect(find.byType(SettingsCollapsibleGroup), findsNothing);
    for (final heading in <String>[
      l10n.appearanceHomeSectionsLabel,
      l10n.appearancePagesSectionLabel,
      l10n.interfaceSongTitlesHeading,
    ]) {
      expect(find.text(heading), findsOneWidget);
    }
    expect(find.text(l10n.homeSectionRecentlyAdded), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('library-page-albums')),
      findsOneWidget,
    );
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets(
    'Keep Song Versions Visible sits under Song Titles and turns off',
    (tester) async {
      tallView(tester);
      final container = await pumpInterface(tester);
      final label = find.text(l10n.appearanceKeepTitleVersionLabel);
      expect(label, findsOneWidget);
      expect(find.text(l10n.appearanceKeepTitleVersionSub), findsOneWidget);
      expect(
        tester.getTopLeft(label).dy,
        greaterThan(
          tester.getTopLeft(find.text(l10n.interfaceSongTitlesHeading)).dy,
        ),
      );
      final tile = find.ancestor(
        of: label,
        matching: find.byType(NavisSwitchListTile),
      );
      expect(tester.widget<NavisSwitchListTile>(tile).value, isTrue);
      await tester.tap(label);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.keepTitleVersionVisible, isFalse);
    },
  );

  testWidgets('a phone shows Home Sections and Page Visibility, never empty', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 2400));
    await pumpInterface(tester);
    expect(find.text('Home & Library'), findsOneWidget); // the AppBar title
    expect(find.text(l10n.appearanceHomeSectionsLabel), findsOneWidget);
    expect(find.text(l10n.appearancePagesSectionLabel), findsOneWidget);
    expect(find.text(l10n.desktopNavbarSectionLabel), findsNothing);
    // Nothing a Look saves lives here.
    expect(find.text(l10n.appearanceThemeModeLabel), findsNothing);
    expect(find.text(l10n.appearanceDensityLabel), findsNothing);
  });

  testWidgets('desktop keeps the back button and the 1040 width, with no '
      'Sidebar section (it moved to Desktop settings)', (tester) async {
    setAdaptiveTestViewport(tester, const Size(1280, 1600));
    await pumpInterface(
      tester,
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: const Size(1280, 1600),
        safePadding: EdgeInsets.zero,
      ),
    );

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(tester.getSize(find.byType(ListView)).width, 1040);
    expect(find.text(l10n.desktopNavbarSectionLabel), findsNothing);
    await expectLater(
      find.byType(InterfaceSettingsScreen),
      matchesGoldenFile('goldens/interface_settings_desktop_workspace.png'),
    );
  });

  // One test per form factor: each pumpInterface opens its own database.
  for (final (name, size) in const [
    ('tablet', Size(1032, 1376)),
    ('phone', Size(412, 915)),
  ]) {
    testWidgets('a $name shows no Sidebar section, style picker or medium '
        'screen toggle (S1a)', (tester) async {
      setAdaptiveTestViewport(tester, size);
      await pumpInterface(
        tester,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: false,
          viewportSize: size,
          safePadding: EdgeInsets.zero,
        ),
      );
      // The page is a long lazy list: look at several screens of it.
      for (var i = 0; i < 12; i++) {
        expect(find.text('Sidebar'), findsNothing);
        expect(find.text(l10n.desktopNavbarStyleSub), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('tabletMediumSidebarToggle')),
          findsNothing,
        );
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
        await tester.pump();
      }
    });
  }

  testWidgets('desktop no longer shows the style selector or auto-hide', (
    tester,
  ) async {
    tallView(tester);
    await pumpInterface(
      tester,
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: const Size(800, 3200),
        safePadding: EdgeInsets.zero,
      ),
    );
    expect(find.text(l10n.desktopNavbarStyleSub), findsNothing);
    expect(find.text(l10n.desktopNavbarAutohideLabel), findsNothing);
  });

  testWidgets('Home Sections and Page Visibility keep their order', (
    tester,
  ) async {
    tallView(tester);
    await pumpInterface(
      tester,
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: const Size(800, 3200),
        safePadding: EdgeInsets.zero,
      ),
    );
    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    expect(
      top(l10n.appearancePagesSectionLabel),
      greaterThan(top(l10n.appearanceHomeSectionsLabel)),
    );
  });

  group('Home sections that need a page', () {
    Finder switchOf(String id) => find.descendant(
      of: find.byKey(ValueKey<String>(id)),
      matching: find.byType(NavisSwitch),
    );

    testWidgets('with the page on, the row is a normal row', (tester) async {
      tallView(tester);
      await pumpInterface(tester);
      expect(find.text(l10n.homeSectionBrowseByGenre), findsOneWidget);
      expect(find.text(l10n.homeSectionYourArtists), findsOneWidget);
      expect(find.text(l10n.homeSectionJumpBackIn), findsOneWidget);
      expect(find.text(l10n.homeSectionQuickPicks), findsOneWidget);
      expect(find.text(l10n.homeSectionNeedsGenresPage), findsNothing);
      expect(find.text(l10n.homeSectionNeedsArtistsPage), findsNothing);
      expect(
        tester.widget<NavisSwitch>(switchOf('browse_by_genre')).onChanged,
        isNotNull,
      );
    });

    testWidgets('with Genres off, the row is disabled and Turn On brings the '
        'page back', (tester) async {
      tallView(tester);
      final container = await pumpInterface(tester, showGenresPage: false);
      expect(find.text(l10n.homeSectionNeedsGenresPage), findsOneWidget);
      expect(find.text(l10n.homeSectionNeedsArtistsPage), findsNothing);
      final toggle = tester.widget<NavisSwitch>(switchOf('browse_by_genre'));
      expect(toggle.onChanged, isNull);
      // The stored value stays: the section is not hidden.
      expect(toggle.value, isTrue);
      await tester.tap(
        find.byKey(const ValueKey<String>('homeSectionTurnOn-browse_by_genre')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.showGenresPage, isTrue);
    });

    testWidgets('with Radio off, the Radio row is disabled and Turn On brings '
        'the page back', (tester) async {
      tallView(tester);
      final container = await pumpInterface(tester, showRadioPage: false);
      expect(find.text(l10n.homeSectionNeedsRadioPage), findsOneWidget);
      expect(find.text(l10n.homeSectionNeedsGenresPage), findsNothing);
      final toggle = tester.widget<NavisSwitch>(switchOf('radio'));
      expect(toggle.onChanged, isNull);
      expect(toggle.value, isTrue);
      await tester.tap(
        find.byKey(const ValueKey<String>('homeSectionTurnOn-radio')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.showRadioPage, isTrue);
    });

    testWidgets('with Artists off, Your Artists says so and Turn On turns '
        'Artists on', (tester) async {
      tallView(tester);
      final container = await pumpInterface(tester, showArtistsPage: false);
      expect(find.text(l10n.homeSectionNeedsArtistsPage), findsOneWidget);
      expect(find.text(l10n.homeSectionNeedsGenresPage), findsNothing);
      expect(
        tester.widget<NavisSwitch>(switchOf('your_artists')).onChanged,
        isNull,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('homeSectionTurnOn-your_artists')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.showArtistsPage, isTrue);
    });
  });

  testWidgets('fits a phone at 2.0x text without overflow', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await pumpInterface(tester, textScaler: const TextScaler.linear(2));
    expect(tester.takeException(), isNull);
  });

  group('focus=libraryPages deep link', () {
    final genresRow = find.byKey(const ValueKey<String>('library-page-genres'));

    Material material(WidgetTester tester) =>
        tester.widget<Material>(genresRow);

    testWidgets(
      'opens Library pages, scrolls to the Genres row and highlights it',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await pumpInterface(
          tester,
          focusLibraryPages: true,
          highlights: const <SetupHighlight>{SetupHighlight.genresPage},
        );
        await tester.pump(const Duration(milliseconds: 500));

        expect(genresRow, findsOneWidget);
        final rect = tester.getRect(genresRow);
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(844));
        expect(genresRow.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: genresRow, matching: find.byType(NewFeatureTag)),
          findsOneWidget,
        );
        final colors = Theme.of(tester.element(genresRow)).colorScheme;
        expect(material(tester).color, colors.primary.withValues(alpha: 0.22));

        await tester.pump(const Duration(seconds: 3));
        expect(material(tester).color, Colors.transparent);
      },
    );

    testWidgets('works on the desktop layout too', (tester) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpInterface(
        tester,
        focusLibraryPages: true,
        highlights: const <SetupHighlight>{SetupHighlight.genresPage},
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 800),
          safePadding: EdgeInsets.zero,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      expect(genresRow, findsOneWidget);
      final rect = tester.getRect(genresRow);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(800));
      expect(genresRow.hitTestable(), findsOneWidget);
      final colors = Theme.of(tester.element(genresRow)).colorScheme;
      expect(material(tester).color, colors.primary.withValues(alpha: 0.22));
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets(
    'mobile Home offers an automatic recommendation preference off by default',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = await pumpInterface(tester);
      final home = find.text('Home Sections');
      await tester.scrollUntilVisible(
        home,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final control = find.widgetWithText(
        SwitchListTile,
        'Automatically Advance Recommendations',
      );
      await tester.scrollUntilVisible(
        control,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<SwitchListTile>(control).value, isFalse);
      await tester.ensureVisible(control);
      await tester.pump();
      await tester.tap(control);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final row = (await tester.runAsync(
        () => container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .watchSettings()
            .firstWhere((row) => row?.homeRecommendationsAutoAdvance == true)
            .timeout(const Duration(seconds: 2)),
      ))!;
      expect(row.homeRecommendationsAutoAdvance, isTrue);
      expect(row.gridArtworkSize, 'auto');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a saved Home order lists New Releases right under You Might Like',
    (tester) async {
      // Saved by 1.4.2, before New Releases existed.
      await pumpInterface(
        tester,
        homeSectionOrder: const <String>[
          'recently_added',
          'random_albums',
          'recently_liked_albums',
          'liked_tracks',
          'recently_played',
          'most_played',
          'recently_played_tracks',
          'frequent_albums',
        ],
      );
      final page = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Home Sections'),
        200,
        scrollable: page,
      );
      await tester.scrollUntilVisible(
        find.text('New Releases'),
        200,
        scrollable: page,
      );
      await tester.pump(const Duration(milliseconds: 500));

      final random = tester.getTopLeft(find.text('You Might Like').last).dy;
      final releases = tester.getTopLeft(find.text('New Releases')).dy;
      final liked = tester
          .getTopLeft(find.text('Recently Liked Albums').last)
          .dy;
      expect(releases, greaterThan(random));
      expect(releases, lessThan(liked));
    },
  );

  group('New tags', () {
    testWidgets('the Page Visibility heading carries the Genres tag', (
      tester,
    ) async {
      tallView(tester);
      await pumpInterface(
        tester,
        highlights: <SetupHighlight>{SetupHighlight.genresPage},
      );
      final heading = find
          .ancestor(
            of: find.text(l10n.appearancePagesSectionLabel),
            matching: find.byType(Row),
          )
          .first;
      expect(
        find.descendant(of: heading, matching: find.byType(NewFeatureTag)),
        findsOneWidget,
      );
    });

    testWidgets('the heading has no tag when nothing is pending', (
      tester,
    ) async {
      tallView(tester);
      await pumpInterface(tester);
      expect(find.byType(NewFeatureTag), findsNothing);
    });

    testWidgets('the Genres tag clears once the page shows it', (tester) async {
      tallView(tester);
      await pumpInterface(
        tester,
        highlights: <SetupHighlight>{SetupHighlight.genresPage},
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(seenOptions, <SetupHighlight>[SetupHighlight.genresPage]);
    });
  });
}
