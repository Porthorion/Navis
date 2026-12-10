import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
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
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/library/presentation/library_section_count_provider.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:navis/src/theme/navis_theme.dart';

/// A [Text] with [data] that is not part of the section strip (which repeats
/// the section headings in the wider bands) or of the preview stage.
Finder pageText(String data) => find.byElementPredicate((element) {
  final widget = element.widget;
  if (widget is! Text || widget.data != data) return false;
  var inBand = false;
  element.visitAncestorElements((ancestor) {
    inBand = ancestor.widget is TabBar || ancestor.widget is ExcludeFocus;
    return !inBand;
  });
  return !inBand;
});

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
    SettingsSearchItem? focus,
    // The real settings stream, so a write reaches the page and its stage.
    bool live = false,
    bool showGenresPage = true,
    bool showArtistsPage = true,
    bool showRadioPage = true,
    ThemeData? theme,
    double? previewColumn,
    bool reduceMotion = false,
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
          if (!live) appSettingsProvider.overrideWithValue(AsyncData(settings)),
          // No counts: the real ones read playlists, and a ListenBrainz token.
          librarySectionCountProvider.overrideWith((ref, section) => null),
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

    final page = InterfaceSettingsScreen(
      focus:
          focus ?? (focusLibraryPages ? SettingsSearchItem.libraryPages : null),
    );
    final screen = previewColumn == null
        ? page
        : SettingsPaneScope(
            pageColumn: 900,
            previewColumn: previewColumn,
            child: page,
          );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: testTheme(
            theme ?? buildLightTheme(defaultColorSchemeSeedColor),
          ),
          // Wired like app.dart: the stages read the setting from the scope.
          builder: (context, child) => Consumer(
            builder: (context, ref, _) => NavisDensityScope(
              density: ref.watch(densityProvider),
              keepTitleVersion: ref.watch(keepTitleVersionVisibleProvider),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: textScaler,
                  disableAnimations: reduceMotion,
                ),
                child: child!,
              ),
            ),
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
      expect(pageText(heading), findsOneWidget);
    }
    expect(pageText(l10n.homeSectionRecentlyAdded), findsOneWidget);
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
      final label = pageText(l10n.appearanceKeepTitleVersionLabel);
      expect(label, findsOneWidget);
      expect(find.text(l10n.appearanceKeepTitleVersionSub), findsOneWidget);
      expect(
        tester.getTopLeft(label).dy,
        greaterThan(
          tester.getTopLeft(pageText(l10n.interfaceSongTitlesHeading)).dy,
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
    expect(tester.getSize(find.byType(SectionPreviewScrollView)).width, 1040);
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
    // Auto-advance is a phone Home carousel setting.
    expect(find.text(l10n.appearanceRecommendationsAutoAdvance), findsNothing);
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
    double top(String text) => tester.getTopLeft(pageText(text)).dy;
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
  group('previews (G4)', () {
    const phone = Size(390, 844);
    // The status bar is 0 in tests: top bar, then the band and its dashes.
    const bandBottom =
        kToolbarHeight + kSectionPreviewBandHeight + kSectionDashZone;

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    Future<void> write(
      WidgetTester tester,
      ProviderContainer container,
      Future<void> Function(dynamic dao) change,
    ) async {
      await tester.runAsync(() async {
        await change(container.read(navisDatabaseProvider).appSettingsDao);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    // Puts the heading's top on the band's bottom edge.
    Future<void> scrollToHeading(WidgetTester tester, String text) async {
      // Sections far below are built lazily: walk down until it is built.
      while (pageText(text).evaluate().isEmpty &&
          position(tester).pixels < position(tester).maxScrollExtent) {
        position(tester).jumpTo(
          math.min(
            position(tester).pixels + 300,
            position(tester).maxScrollExtent,
          ),
        );
        await tester.pump();
      }
      final top = tester.getTopLeft(pageText(text)).dy;
      position(tester).jumpTo(position(tester).pixels + top - bandBottom);
      await tester.pumpAndSettle();
    }

    testWidgets('three sections, their stages in order, Song Titles at rest', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, phone);
      await pumpInterface(tester);
      expect(find.byType(SectionPreviewScrollView), findsOneWidget);
      final sections = tester
          .widget<SectionPreviewScrollView>(
            find.byType(SectionPreviewScrollView),
          )
          .sections;
      expect(sections.map((s) => s.label), <String>[
        l10n.interfaceSongTitlesHeading,
        l10n.appearanceHomeSectionsLabel,
        l10n.appearancePagesSectionLabel,
      ]);
      expect(sections.map((s) => s.stage.runtimeType), <Type>[
        SongTitlesPreviewStage,
        HomeSectionsPreviewStage,
        LibraryPagesPreviewStage,
      ]);
      // At scroll 0 the band shows Song Titles; the row and the next heading
      // are on screen under it.
      expect(find.byType(SongTitlesPreviewStage), findsOneWidget);
      expect(
        find.text(l10n.appearancePreviewLabel(l10n.interfaceSongTitlesHeading)),
        findsOneWidget,
      );
      final keep = tester.getRect(
        find.text(l10n.appearanceKeepTitleVersionLabel),
      );
      expect(keep.top, greaterThanOrEqualTo(bandBottom));
      expect(keep.bottom, lessThan(844));
      final home = tester.getTopLeft(
        find.text(l10n.appearanceHomeSectionsLabel),
      );
      expect(home.dy, greaterThan(keep.bottom));
      expect(home.dy, lessThan(844));
    });

    group('Song Titles stage', () {
      const suffix = '(Remastered 2011)';
      Finder sample() => find.byKey(const ValueKey<String>('songTitlesSample'));

      testWidgets('keeps the version on, plain ellipsis off, follows the '
          'real switch', (tester) async {
        final inter = FontLoader(navisFontFamily)
          ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
        await inter.load();
        setAdaptiveTestViewport(tester, phone);
        final container = await pumpInterface(tester, live: true);
        await tester.pump(const Duration(milliseconds: 300));

        Finder suffixText() =>
            find.descendant(of: sample(), matching: find.text(' $suffix'));
        // On: the base is shortened and the version stays whole.
        expect(suffixText(), findsOneWidget);
        final base = find.descendant(
          of: sample(),
          matching: find.text('Low Tide Over the Harbour Signals'),
        );
        expect(
          tester.renderObject<RenderParagraph>(base).didExceedMaxLines,
          isTrue,
        );
        expect(
          tester.renderObject<RenderParagraph>(suffixText()).didExceedMaxLines,
          isFalse,
        );

        await tester.tap(find.text(l10n.appearanceKeepTitleVersionLabel));
        await tester.pump();
        await write(tester, container, (_) async {});
        expect(
          container.read(keepTitleVersionVisibleProvider),
          isFalse,
          reason: 'the switch wrote the setting',
        );
        // Off: one plain Text for the whole title, ending in an ellipsis.
        expect(suffixText(), findsNothing);
        final plain = find.descendant(
          of: sample(),
          matching: find.byType(Text),
        );
        expect(plain, findsOneWidget);
        expect(
          tester.widget<Text>(plain).data,
          'Low Tide Over the Harbour Signals $suffix',
        );
        expect(
          tester.renderObject<RenderParagraph>(plain).didExceedMaxLines,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('scrolling to a heading swaps the stage and the label', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, phone);
      await pumpInterface(tester);
      await scrollToHeading(tester, l10n.appearanceHomeSectionsLabel);
      expect(find.byType(HomeSectionsPreviewStage), findsOneWidget);
      expect(find.byType(SongTitlesPreviewStage), findsNothing);
      expect(
        find.text(
          l10n.appearancePreviewLabel(l10n.appearanceHomeSectionsLabel),
        ),
        findsOneWidget,
      );
      await scrollToHeading(tester, l10n.appearancePagesSectionLabel);
      expect(find.byType(LibraryPagesPreviewStage), findsOneWidget);
      expect(find.byType(HomeSectionsPreviewStage), findsNothing);
      expect(
        find.text(
          l10n.appearancePreviewLabel(l10n.appearancePagesSectionLabel),
        ),
        findsOneWidget,
      );
    });

    group('search deep links', () {
      testWidgets('keepVersions lands on its row, clear of the band', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, phone);
        await pumpInterface(tester, focus: SettingsSearchItem.keepVersions);
        await tester.pump(const Duration(milliseconds: 500));
        final row = find.text(l10n.appearanceKeepTitleVersionLabel);
        expect(row, findsOneWidget);
        final rect = tester.getRect(row);
        expect(rect.top, greaterThanOrEqualTo(bandBottom));
        expect(rect.bottom, lessThanOrEqualTo(844));
        expect(row.hitTestable(), findsOneWidget);
      });

      testWidgets('libraryPages lands clear of the band and tints Genres', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, phone);
        await pumpInterface(tester, focusLibraryPages: true);
        await tester.pump(const Duration(milliseconds: 500));
        final genres = find.byKey(
          const ValueKey<String>('library-page-genres'),
        );
        expect(genres, findsOneWidget);
        expect(
          tester.getRect(genres).top,
          greaterThanOrEqualTo(bandBottom - 1),
          reason: 'not under the pinned band',
        );
        expect(genres.hitTestable(), findsOneWidget);
        final colors = Theme.of(tester.element(genres)).colorScheme;
        expect(
          tester.widget<Material>(genres).color,
          colors.primary.withValues(alpha: 0.22),
        );
        await tester.pump(const Duration(seconds: 3));
      });
    });

    testWidgets('a Home row dragged near the pinned band edge still drops '
        'where it is let go', (tester) async {
      setAdaptiveTestViewport(tester, phone);
      final container = await pumpInterface(tester, live: true);
      await scrollToHeading(tester, l10n.appearanceHomeSectionsLabel);
      // Bring the third row (You Might Like) just under the band edge.
      final row = find.byKey(
        const ValueKey<String>(HomeSectionIds.randomAlbums),
      );
      final rowTop = tester.getTopLeft(row).dy;
      position(tester)
          .jumpTo(position(tester).pixels + rowTop - bandBottom - 8);
      await tester.pump(const Duration(milliseconds: 100));
      final handle = find.descendant(
        of: row,
        matching: find.byIcon(Icons.drag_handle),
      );
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      // Up one row: the title the gesture lands on is Quick Picks.
      for (var i = 1; i <= 8; i++) {
        await gesture.moveBy(const Offset(0, -8));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      await write(tester, container, (_) async {});
      final saved = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      final order = (jsonDecode(saved!.homeSectionOrder!) as List)
          .cast<String>();
      expect(order.take(3), <String>[
        HomeSectionIds.jumpBackIn,
        HomeSectionIds.randomAlbums,
        HomeSectionIds.quickPicks,
      ]);
    });

    // scrollToHeading cannot reach the first heading (it jumps to the end
    // when the heading is not built, and Song Titles is then gone).
    Future<void> showStage(WidgetTester tester, String heading) async {
      if (heading == l10n.interfaceSongTitlesHeading) {
        position(tester).jumpTo(0);
        await tester.pumpAndSettle();
      } else {
        await scrollToHeading(tester, heading);
      }
    }

    final stageTypes = <(String, Type)>[
      (l10n.interfaceSongTitlesHeading, SongTitlesPreviewStage),
      (l10n.appearanceHomeSectionsLabel, HomeSectionsPreviewStage),
      (l10n.appearancePagesSectionLabel, LibraryPagesPreviewStage),
    ];

    group('wide windows', () {
      for (final (name, size, desktop) in const <(String, Size, bool)>[
        ('tablet 1200x900', Size(1200, 900), false),
        ('desktop 1280x800', Size(1280, 800), true),
        ('desktop 1100x800', Size(1100, 800), true),
      ]) {
        testWidgets('$name: the stage sits in the preview column, no band', (
          tester,
        ) async {
          setAdaptiveTestViewport(tester, size);
          await pumpInterface(
            tester,
            previewColumn: 300,
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktop,
              viewportSize: size,
              safePadding: EdgeInsets.zero,
            ),
          );
          expect(find.byType(SliverPersistentHeader), findsNothing);
          final frame = find.byKey(
            const ValueKey<String>('sectionPreviewFrame'),
          );
          expect(frame, findsOneWidget);
          Finder inFrame(Type t) => find.descendant(
            of: frame,
            matching: find.byWidgetPredicate((w) => w.runtimeType == t),
          );
          expect(inFrame(SongTitlesPreviewStage), findsOneWidget);
          // The section list under the frame jumps the page; the column
          // follows it to Page Visibility.
          await tester.tap(pageText(l10n.appearancePagesSectionLabel));
          await tester.pumpAndSettle();
          expect(inFrame(LibraryPagesPreviewStage), findsOneWidget);
          expect(inFrame(SongTitlesPreviewStage), findsNothing);
          expect(tester.takeException(), isNull);
        });
      }
    });

    testWidgets('a short window is a plain list: no band, no stage, no crash', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 500));
      await pumpInterface(tester);
      expect(find.byType(SongTitlesPreviewStage), findsNothing);
      expect(find.byType(HomeSectionsPreviewStage), findsNothing);
      expect(find.byType(LibraryPagesPreviewStage), findsNothing);
      expect(find.text(l10n.appearanceKeepTitleVersionLabel), findsOneWidget);
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('2.0x text at 320x640: every stage, no overflow', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(320, 640));
      await pumpInterface(tester, textScaler: const TextScaler.linear(2));
      expect(tester.takeException(), isNull);
      for (final (heading, stage) in stageTypes) {
        await showStage(tester, heading);
        expect(
          find.byWidgetPredicate((w) => w.runtimeType == stage),
          findsOneWidget,
          reason: heading,
        );
        expect(tester.takeException(), isNull, reason: heading);
      }
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    for (final (name, theme) in <(String, ThemeData)>[
      ('light', buildLightTheme(defaultColorSchemeSeedColor)),
      ('dark', buildDarkTheme(defaultColorSchemeSeedColor)),
      ('AMOLED', buildOledTheme(defaultColorSchemeSeedColor)),
    ]) {
      testWidgets('$name: every stage renders', (tester) async {
        setAdaptiveTestViewport(tester, phone);
        await pumpInterface(tester, theme: theme);
        for (final (heading, stage) in stageTypes) {
          await showStage(tester, heading);
          expect(
            find.byWidgetPredicate((w) => w.runtimeType == stage),
            findsOneWidget,
            reason: '$name $heading',
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    for (final reduced in <bool>[false, true]) {
      testWidgets(
        'hiding a Home section ${reduced ? 'swaps at once under '
                  'Reduce Motion' : 'crossfades'}',
        (tester) async {
          setAdaptiveTestViewport(tester, phone);
          final container = await pumpInterface(
            tester,
            live: true,
            reduceMotion: reduced,
          );
          await scrollToHeading(tester, l10n.appearanceHomeSectionsLabel);
          final first = find.byKey(
            const ValueKey<String>(
              'homeStageSection-${HomeSectionIds.jumpBackIn}',
            ),
          );
          expect(first, findsOneWidget);
          await tester.runAsync(() async {
            await container
                .read(navisDatabaseProvider)
                .appSettingsDao
                .updateHomeSectionsHidden(
                  jsonEncode(<String>[HomeSectionIds.jumpBackIn]),
                );
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          // Motion on: the old tiles are still fading out a frame later.
          expect(first, reduced ? findsNothing : findsOneWidget);
          await tester.pump(const Duration(milliseconds: 300));
          expect(first, findsNothing);
        },
      );
    }

    testWidgets('semantics: the band label is read, never the stages', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, phone);
      final handle = tester.ensureSemantics();
      await pumpInterface(tester);
      for (final (heading, stage) in stageTypes) {
        await showStage(tester, heading);
        expect(
          find.bySemanticsLabel(l10n.appearancePreviewLabel(heading)),
          findsOneWidget,
          reason: heading,
        );
        expect(
          find.ancestor(
            of: find.byWidgetPredicate((w) => w.runtimeType == stage),
            matching: find.byType(ExcludeSemantics),
          ),
          findsWidgets,
          reason: '$heading stage is excluded',
        );
      }
      await showStage(tester, l10n.interfaceSongTitlesHeading);
      expect(find.bySemanticsLabel(RegExp('Low Tide')), findsNothing);
      handle.dispose();
    });
  });
}
