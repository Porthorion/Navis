import 'package:navis/src/theme/navis_color_style.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter/services.dart'
    show FontLoader, LogicalKeyboardKey, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_pickers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_corner_style.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:visibility_detector/visibility_detector.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/matching_look.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

/// Pending highlights that really clear when an option is marked seen, like
/// the production provider does.
class _LivePending extends Notifier<Set<SetupHighlight>> {
  _LivePending(this._initial);

  final Set<SetupHighlight> _initial;

  @override
  Set<SetupHighlight> build() => _initial;

  void clear(SetupHighlight option) =>
      state = <SetupHighlight>{...state}..remove(option);
}

final _livePendingProvider =
    NotifierProvider<_LivePending, Set<SetupHighlight>>(
      () => _LivePending(const <SetupHighlight>{}),
    );

/// A [Text] with [data] that is neither a tab of the section strip (which
/// repeats the section headings in the wider bands) nor part of the preview
/// stage (which captions itself with the same names).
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

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    seenOptions.clear();
    // Phone wording unless a test opts into the desktop runtime.
    debugDesktopRuntimeOverride = false;
  });
  tearDown(() => debugDesktopRuntimeOverride = null);

  // Two-pane Settings with room hands the page a preview column.
  Widget screen(
    AppearancePage? page,
    SettingsSearchItem? focus,
    double? column,
  ) {
    final child = AppearanceSettingsScreen(page: page, focus: focus);
    return column == null
        ? child
        : SettingsPaneScope(
            pageColumn: 900,
            previewColumn: column,
            child: child,
          );
  }

  Future<ProviderContainer> pumpAppearance(
    WidgetTester tester, {
    int? colorSeed,
    List<int> customPresets = const <int>[],
    bool dynamicAlbumColorEnabled = false,
    AdaptiveContext? adaptiveContext,
    TextScaler textScaler = TextScaler.noScaling,
    TextDirection textDirection = TextDirection.ltr,
    String? themeMode,
    String? colorStyle,
    bool nightScheduleEnabled = false,
    int? nightStartMinutes,
    int? nightEndMinutes,
    String? autoThemeSource,
    int? autoDarkStartMinutes,
    int? autoDarkEndMinutes,
    List<AppearanceLook> looks = const <AppearanceLook>[],
    bool noSavedLooks = false,
    bool autoLooksEnabled = false,
    String? autoLightLookId,
    String? autoDarkLookId,
    DateTime Function()? now,
    Set<SetupHighlight> highlights = const <SetupHighlight>{},
    bool clearWhenSeen = false,
    bool settle = true,
    NowPlayingBackground? nowPlayingBackground,
    String? miniPlayerStyle,
    String? navBarStyle,
    bool? navHideOnScroll,
    String? playerSeparation,
    String? floatingNavLabels,
    String? waveformSeekBar,
    String? waveformStyle,
    bool performanceActive = false,
    String? nowPlayingLayout,
    String? lyricsModeStyle,
    bool nowPlayingFullCover = false,
    bool flatSurfaces = false,
    FlatAreas flatAreas = const FlatAreas(),
    bool albumArtShade = false,
    bool albumArtColoredShade = false,
    AppearancePage? page = AppearancePage.colors,
    SettingsSearchItem? focus,
    ThemeData? theme,
    double? previewColumn,
  }) async {
    if (adaptiveContext == null &&
        tester.view.physicalSize / tester.view.devicePixelRatio ==
            const Size(800, 600)) {
      // Tall enough that the style tiles, schedule rows and colour grid build.
      tester.view.physicalSize = const Size(800, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    final database = createTestDatabase();
    await tester.runAsync(database.appSettingsDao.getSettings);
    final base = const AppSettingsModel.defaults().copyWith(
      colorSchemeSeed: colorSeed,
      dynamicAlbumColorEnabled: dynamicAlbumColorEnabled,
      themeMode: themeMode,
      colorStyle: colorStyle,
      // Pre-2.0 look unless a test asks otherwise (TI1-a).
      nowPlayingBackground: nowPlayingBackground ?? NowPlayingBackground.tinted,
      miniPlayerStyle: miniPlayerStyle,
      navBarStyle: navBarStyle,
      navHideOnScroll: navHideOnScroll,
      playerSeparation: playerSeparation,
      floatingNavLabels: floatingNavLabels,
      waveformSeekBar: waveformSeekBar,
      waveformStyle: waveformStyle,
      nowPlayingLayout: nowPlayingLayout ?? 'classic',
      lyricsModeStyle: lyricsModeStyle,
      nowPlayingFullCover: nowPlayingFullCover,
      flatSurfaces: flatSurfaces,
      flatAreas: flatAreas,
      albumArtShade: albumArtShade,
      albumArtColoredShade: albumArtColoredShade,
      nightScheduleEnabled: nightScheduleEnabled,
      nightScheduleStartMinutes: nightStartMinutes,
      nightScheduleEndMinutes: nightEndMinutes,
      autoThemeSource: autoThemeSource,
      autoDarkStartMinutes: autoDarkStartMinutes,
      autoDarkEndMinutes: autoDarkEndMinutes,
      appearanceLooks: looks,
      autoLooksEnabled: autoLooksEnabled,
      autoLightLookId: autoLightLookId,
      autoDarkLookId: autoDarkLookId,
    );
    // No Look pill over the page unless the test saved Looks itself.
    final settings = looks.isEmpty && !noSavedLooks
        ? withMatchingAppearanceLook(base)
        : base;
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
          if (now != null) nowProvider.overrideWithValue(now),
          if (performanceActive)
            performanceModeActiveProvider.overrideWithValue(true),
          // Schedule timing has provider coverage; this UI harness has no app
          // container lifecycle to own the production boundary timer.
          effectiveColorStyleProvider.overrideWithValue(
            NavisColorStyle.parse(settings.colorStyle),
          ),
          if (clearWhenSeen)
            pendingSetupHighlightsProvider.overrideWith(
              (ref) => ref.watch(_livePendingProvider),
            )
          else
            pendingSetupHighlightsProvider.overrideWithValue(highlights),
          if (clearWhenSeen)
            _livePendingProvider.overrideWith(() => _LivePending(highlights)),
          setupHighlightsServiceProvider.overrideWith(
            (ref) => SetupHighlightsService(() async {}, () async {}, (
              option,
            ) async {
              seenOptions.add(option);
              if (clearWhenSeen)
                ref.read(_livePendingProvider.notifier).clear(option);
            }),
          ),
          customColorPresetsProvider.overrideWithValue(
            AsyncData(customPresets),
          ),
        ],
      ),
    );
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
          theme: testTheme(
            theme ?? buildLightTheme(defaultColorSchemeSeedColor),
          ),
          builder: (context, child) => Directionality(
            textDirection: textDirection,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child!,
            ),
          ),
          home: adaptiveContext == null
              ? screen(page, focus, previewColumn)
              : AdaptiveContextScope(
                  adaptiveContext: adaptiveContext,
                  child: screen(page, focus, previewColumn),
                ),
        ),
      ),
    );
    if (adaptiveContext == null && settle) {
      await tester.pumpAndSettle();
    } else if (adaptiveContext == null) {
      await tester.pump(const Duration(milliseconds: 500));
    } else {
      await tester.pump();
    }
    return container;
  }

  /// Scheduled Auto keeps a boundary timer in the container, and the test
  /// framework checks for pending timers before the tear-downs run.
  Future<void> releasePage(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  }

  /// The accent grid's custom-colour button.
  final customColorAdd = find.descendant(
    of: find.byType(ColorSchemeGrid),
    matching: find.byIcon(Icons.add),
  );

  AnimatedContainer chip(WidgetTester tester, String key) {
    return tester.widget<AnimatedContainer>(
      find.byKey(ValueKey<String>('colorChip-$key')),
    );
  }

  BoxDecoration chipDecoration(WidgetTester tester, String key) {
    return chip(tester, key).decoration! as BoxDecoration;
  }

  testWidgets('theme selector stays horizontal on a phone-width surface', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    // The test font (Ahem) is far wider than a real one.
    await tester.runAsync(
      (FontLoader(
        'TestInter',
      )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'TestInter'),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ThemeModeSelector(currentMode: 'system', onChanged: (_) {}),
        ),
      ),
    );

    final selector = tester.widget<SegmentedButton<String>>(
      find.byType(SegmentedButton<String>),
    );
    expect(selector.direction, Axis.horizontal);
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
    expect(find.text('OLED'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in <double>[1.0, 1.3, 2.0, 3.0]) {
    for (final width in <double>[320, 360, 412]) {
      testWidgets('Theme Mode labels are whole at ${scale}x on $width dp '
          '(#611)', (tester) async {
        setAdaptiveTestViewport(tester, Size(width, 800));
        // The test font (Ahem) is far wider than a real one.
        await tester.runAsync(
          (FontLoader(
            'TestInter',
          )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(fontFamily: 'TestInter'),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: ThemeModeSelector(currentMode: 'system', onChanged: (_) {}),
            ),
          ),
        );
        for (final label in <String>['Light', 'Dark', 'OLED', 'Auto']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(label),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
          final oneLine = TextPainter(
            text: paragraph.text,
            textDirection: TextDirection.ltr,
            textScaler: paragraph.textScaler,
          )..layout();
          expect(
            paragraph.size.height,
            moreOrLessEquals(oneLine.height, epsilon: 0.5),
            reason: '$label wrapped',
          );
        }
        // Phones never show the segment icons.
        expect(find.byIcon(Icons.light_mode_outlined), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('uses white for implicit default', (tester) async {
    await pumpAppearance(tester);

    final defaultDecoration = chipDecoration(tester, 'default');
    expect((defaultDecoration.border! as Border).top.width, 3);

    final orangeValue = Colors.orange.toARGB32();
    final orangeKey = 'preset-$orangeValue';
    final orangeDecoration = chipDecoration(tester, orangeKey);
    expect((orangeDecoration.border! as Border).top.width, 1);
  });

  testWidgets('uses default chip for explicit saved white', (tester) async {
    await pumpAppearance(
      tester,
      colorSeed: defaultColorSchemeSeedColor.toARGB32(),
    );

    final defaultDecoration = chipDecoration(tester, 'default');
    expect((defaultDecoration.border! as Border).top.width, 3);
  });

  testWidgets('keeps explicit orange distinct from default', (tester) async {
    final orangeValue = Colors.orange.toARGB32();
    final orangeKey = 'preset-$orangeValue';

    await pumpAppearance(tester, colorSeed: orangeValue);
    await tester.pumpAndSettle();

    final explicitDefaultDecoration = chipDecoration(tester, 'default');
    final explicitOrangeDecoration = chipDecoration(tester, orangeKey);
    expect((explicitDefaultDecoration.border! as Border).top.width, 1);
    expect((explicitOrangeDecoration.border! as Border).top.width, 3);
  });

  testWidgets('default white chip has a visible contrast treatment', (
    tester,
  ) async {
    final whiteValue = Colors.white.toARGB32();
    await pumpAppearance(tester, colorSeed: whiteValue);

    final decoration = chipDecoration(tester, 'default');
    expect((decoration.border! as Border).top.width, 3);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('colorChip-default')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
  });

  testWidgets('does not render a separate white preset chip', (tester) async {
    await pumpAppearance(tester);

    expect(
      find.byKey(
        ValueKey<String>(
          'colorChip-preset-${defaultColorSchemeSeedColor.toARGB32()}',
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('custom colors merge into gradient order and show named badge', (
    tester,
  ) async {
    final customWarm = const Color(0xFFFFB000).toARGB32();
    final customGrey = const Color(0xFF777777).toARGB32();
    final customCoral = const Color(0xFFFF7F50).toARGB32();
    await pumpAppearance(
      tester,
      customPresets: <int>[
        customWarm,
        Colors.orange.toARGB32(),
        defaultColorSchemeSeedColor.toARGB32(),
        customCoral,
        customGrey,
        customGrey,
      ],
    );

    final orangeFinder = find.byKey(
      ValueKey<String>('colorChip-preset-${Colors.orange.toARGB32()}'),
    );
    final customWarmFinder = find.byKey(
      ValueKey<String>('colorChip-custom-$customWarm'),
    );
    final amberFinder = find.byKey(
      ValueKey<String>('colorChip-preset-${Colors.amber.toARGB32()}'),
    );

    expect(customWarmFinder, findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('customColorBadge-custom-$customWarm')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey<String>('customColorBadge-custom-${Colors.orange.toARGB32()}'),
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        ValueKey<String>(
          'customColorBadge-custom-${defaultColorSchemeSeedColor.toARGB32()}',
        ),
      ),
      findsNothing,
    );
    expect(
      find.byKey(ValueKey<String>('colorChip-custom-$customGrey')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        lookupAppLocalizations(const Locale('en'))
            .appearanceColorCustomSemantics('Custom: Coral'),
      ),
      findsOneWidget,
    );

    final orangeX = tester.getTopLeft(orangeFinder).dx;
    final customX = tester.getTopLeft(customWarmFinder).dx;
    final amberX = tester.getTopLeft(amberFinder).dx;
    expect(orangeX, lessThan(customX));
    expect(customX, lessThan(amberX));
  });

  testWidgets('saving exact default white stores null seed and no preset', (
    tester,
  ) async {
    final container = await pumpAppearance(
      tester,
      colorSeed: Colors.orange.toARGB32(),
    );

    // Scroll only as far as the custom-colour chip so the continuously
    // animating shape previews further down stay unbuilt.
    await tester.ensureVisible(customColorAdd);
    await tester.pump();
    await tester.tap(customColorAdd);
    // Shape previews animate continuously once scrolled near; wait only for
    // finite transitions.
    await tester.pump(const Duration(milliseconds: 500));
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.enterText(
      find.widgetWithText(TextField, l10n.appearanceColorPickerHexLabel),
      'FFFFFF',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(l10n.appearanceColorPickerSave));
    await tester.pump(const Duration(milliseconds: 500));

    final database = container.read(navisDatabaseProvider);
    final settings = await database.appSettingsDao.getSettings();
    expect(settings?.colorSchemeSeed, isNull);
    expect(settings?.customColorPresets, isNull);
  });

  testWidgets('color style tiles fit a phone and save the chosen style', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(360, 1400));
    final container = await pumpAppearance(tester);

    final tiles = <Finder>[
      for (final key in <String>['neutral', 'pastel', 'immersive', 'night'])
        find.byKey(ValueKey<String>('colorStyleTile-$key')),
    ];
    for (final tile in tiles) {
      expect(tile, findsOneWidget);
    }
    // Four tiles share one row at phone width.
    final firstTop = tester.getTopLeft(tiles.first).dy;
    for (final tile in tiles.skip(1)) {
      expect(tester.getTopLeft(tile).dy, firstTop);
    }
    expect(tester.getTopRight(tiles.last).dx, lessThanOrEqualTo(360));

    await tester.tap(tiles[1]);
    await tester.pump();
    final database = container.read(navisDatabaseProvider);
    final settings = await tester.runAsync(database.appSettingsDao.getSettings);
    expect(settings?.colorStyle, 'pastel');
  });

  testWidgets('dynamic album color sits directly under the accent grid', (
    tester,
  ) async {
    await pumpAppearance(tester, dynamicAlbumColorEnabled: true);

    final l10n = lookupAppLocalizations(const Locale('en'));
    final dynamicRow = pageText(l10n.appearanceDynamicAlbumColorLabel);
    await tester.scrollUntilVisible(
      dynamicRow,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text(l10n.appearanceDynamicAlbumColorSub), findsOneWidget);
    expect(find.text(l10n.appearanceColorSchemeDynamicSub), findsOneWidget);
    expect(
      l10n.appearanceColorSchemeDynamicSub,
      startsWith('Dynamic Album Color is on'),
    );
    final custom = tester.getBottomLeft(customColorAdd);
    expect(tester.getTopLeft(dynamicRow).dy, greaterThan(custom.dy));
  });

  testWidgets('Keep Song Versions Visible is not on the Colors page', (
    tester,
  ) async {
    await pumpAppearance(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.appearanceKeepTitleVersionLabel), findsNothing);
  });

  testWidgets('artwork choices wrap and save on a phone with large text', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(320, 800));
    final container = await pumpAppearance(
      tester,
      page: AppearancePage.layout,
      textScaler: const TextScaler.linear(2),
    );
    // Shape previews animate continuously; wait only for finite transitions.
    final small = find.widgetWithText(ChoiceChip, 'Small');
    await tester.scrollUntilVisible(
      small,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(small);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final row = (await tester.runAsync(
      () => container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .watchSettings()
          .firstWhere((row) => row?.gridArtworkSize == 'small')
          .timeout(const Duration(seconds: 2)),
    ))!;
    expect(row.gridArtworkSize, 'small');
    expect(row.homeRecommendationsAutoAdvance, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop themes uses a focused settings workspace', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1280, 800));
    await pumpAppearance(
      tester,
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: const Size(1280, 800),
        safePadding: EdgeInsets.zero,
      ),
    );

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(tester.getSize(find.byType(SectionPreviewScrollView)).width, 1040);
    await expectLater(
      find.byType(AppearanceSettingsScreen),
      matchesGoldenFile('goldens/themes_settings_desktop_workspace.png'),
    );
  });

  group('sections', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    void tallView(WidgetTester tester, {double width = 800}) {
      tester.view.physicalSize = Size(width, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    double top(WidgetTester tester, String text) =>
        tester.getTopLeft(pageText(text).first).dy;

    Future<void> expectPageOrder(
      WidgetTester tester,
      AppearancePage page,
      List<String> ordered, {
      String? themeMode,
    }) async {
      // Layout is checked at phone width: the Mini Player Style row is
      // phone-only.
      tallView(tester, width: page == AppearancePage.layout ? 390 : 800);
      await pumpAppearance(
        tester,
        page: page,
        themeMode: themeMode,
        settle: false,
      );
      for (final text in ordered) {
        expect(pageText(text), findsOneWidget, reason: text);
      }
      for (var i = 1; i < ordered.length; i++) {
        expect(
          top(tester, ordered[i]),
          greaterThan(top(tester, ordered[i - 1])),
          reason: '${ordered[i - 1]} before ${ordered[i]}',
        );
      }
      expect(find.text(l10n.appearanceHomeSectionsLabel), findsNothing);
      expect(find.text(l10n.appearanceKeepTitleVersionLabel), findsNothing);
      expect(find.text(l10n.appearancePagesSectionLabel), findsNothing);
    }

    final colorsOrder = <String>[
      l10n.appearanceThemeModeLabel,
      l10n.appearanceOledForAutoLabel,
      l10n.appearanceColorStyleLabel,
      l10n.appearanceColorSchemeLabel,
      l10n.appearanceDynamicAlbumColorLabel,
      l10n.appearanceColorTuningLabel,
      l10n.appearanceNightScheduleLabel,
      l10n.appearanceAlbumArtShadeLabel,
    ];
    final layoutOrder = <String>[
      l10n.appearanceNowPlayingBackgroundLabel,
      l10n.appearanceMiniPlayerStyleLabel,
      l10n.appearanceDensityLabel,
      l10n.appearanceArtworkSizeLabel,
      l10n.appearanceArtistViewModeLabel,
    ];
    final shapeOrder = <String>[
      l10n.appearanceCornerStyleLabel,
      l10n.appearanceNpArtShapeLabel,
      l10n.appearanceCoverArtShapeSubLabel,
      l10n.appearanceArtistCardShapeLabel,
      l10n.appearanceFlatSurfacesLabel,
    ];

    testWidgets('Colors lists its controls in board order', (tester) async {
      await expectPageOrder(
        tester,
        AppearancePage.colors,
        colorsOrder,
        themeMode: 'system',
      );
    });

    testWidgets('Layout lists its controls in board order', (tester) async {
      await expectPageOrder(tester, AppearancePage.layout, layoutOrder);
    });

    testWidgets('Shape lists its controls in board order', (tester) async {
      await expectPageOrder(tester, AppearancePage.shape, shapeOrder);
    });

    for (final width in <double>[390, 800]) {
      testWidgets('Shape selectors all span the page column at $width', (
        tester,
      ) async {
        tallView(tester, width: width);
        await pumpAppearance(
          tester,
          page: AppearancePage.shape,
          themeMode: 'system',
          settle: false,
        );
        final corner = tester.getRect(
          find.byKey(const ValueKey<String>('cornerStyleSelector')),
        );
        final art = find.byType(SegmentedButton<String>);
        expect(art, findsNWidgets(3), reason: 'Cover, Library, Artist Card');
        for (var i = 0; i < 3; i++) {
          final rect = tester.getRect(art.at(i));
          expect(rect.left, corner.left, reason: 'selector $i left');
          expect(rect.right, corner.right, reason: 'selector $i right');
        }
      });
    }

    // Corner Style's glyphs go when three labels and glyphs cannot fit.
    for (final (width, glyphs) in <(double, bool)>[
      (360, false),
      (412, true),
      (800, true),
    ]) {
      testWidgets('Corner Style shows its glyphs only when they fit: '
          '$width dp', (tester) async {
        tallView(tester, width: width);
        await tester.runAsync(
          (FontLoader(
            'TestInter',
          )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
        );
        await pumpAppearance(
          tester,
          page: AppearancePage.shape,
          themeMode: 'system',
          settle: false,
          theme: ThemeData(fontFamily: 'TestInter'),
        );
        final selector = find.byKey(
          const ValueKey<String>('cornerStyleSelector'),
        );
        final button = tester.widget<SegmentedButton<NavisCornerStyle>>(
          selector,
        );
        expect(
          button.segments.every((s) => (s.icon != null) == glyphs),
          isTrue,
        );
        for (final text
            in find
                .descendant(of: selector, matching: find.byType(Text))
                .evaluate()) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.byWidget(text.widget),
          );
          expect(paragraph.didExceedMaxLines, isFalse);
        }
      });
    }

    testWidgets('Corner Style and Cover Shape selectors share their edges', (
      tester,
    ) async {
      tallView(tester, width: 390);
      await pumpAppearance(
        tester,
        page: AppearancePage.shape,
        themeMode: 'system',
        settle: false,
      );
      final corner = tester.getRect(
        find.byKey(const ValueKey<String>('cornerStyleSelector')),
      );
      final cover = tester.getRect(find.byType(SegmentedButton<String>).first);
      expect(corner.left, cover.left);
      expect(corner.right, cover.right);
    });

    // Selectors are full width at every size, one line tall and one height:
    // a label never wraps ("Rounde / d") and 360 dp never cuts one at 1.0x.
    for (final page in <AppearancePage>[
      AppearancePage.shape,
      AppearancePage.layout,
    ]) {
      for (final width in <double>[360, 375, 800]) {
        for (final scale in <double>[1, 2]) {
          testWidgets('${page.name} selectors keep labels on one line at '
              '$width dp, ${scale}x', (tester) async {
            tallView(tester, width: width);
            // The test font (Ahem) is far wider than a real one.
            await tester.runAsync(
              (FontLoader(
                    'TestInter',
                  )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf')))
                  .load,
            );
            await pumpAppearance(
              tester,
              page: page,
              themeMode: 'system',
              settle: false,
              textScaler: TextScaler.linear(scale),
              theme: ThemeData(fontFamily: 'TestInter'),
            );
            final selectors = find.byWidgetPredicate(
              (w) => w is SegmentedButton && w.segments.length > 1,
            );
            expect(selectors, findsWidgets);
            final column = <double>[];
            for (final selector in selectors.evaluate()) {
              final rect = tester.getRect(find.byWidget(selector.widget));
              column.add(rect.height);
              final texts = find.descendant(
                of: find.byWidget(selector.widget),
                matching: find.byType(Text),
              );
              for (final text in texts.evaluate()) {
                final paragraph = tester.renderObject<RenderParagraph>(
                  find.byWidget(text.widget),
                );
                final label = paragraph.text.toPlainText();
                // The unkeyed selectors are the ones G3-fix2 owns; Mini Player
                // Style and Corner Style (G1b) share their full-width rule.
                if (scale == 1 &&
                    (selector.widget.key == null ||
                        selector.widget.key ==
                            const ValueKey<String>('miniPlayerStyleSelector') ||
                        selector.widget.key ==
                            const ValueKey<String>('cornerStyleSelector'))) {
                  expect(paragraph.didExceedMaxLines, isFalse, reason: label);
                }
                final oneLine = TextPainter(
                  text: paragraph.text,
                  textDirection: TextDirection.ltr,
                  textScaler: paragraph.textScaler,
                )..layout();
                expect(
                  paragraph.size.height,
                  moreOrLessEquals(oneLine.height, epsilon: 0.5),
                  reason: '$label wrapped',
                );
              }
            }
            expect(
              column.every((h) => h == column.first),
              isTrue,
              reason: 'selector heights $column',
            );
            // Every selector spans the same column.
            final first = tester.getRect(selectors.first);
            for (var i = 1; i < selectors.evaluate().length; i++) {
              final rect = tester.getRect(selectors.at(i));
              expect(rect.left, first.left, reason: 'selector $i left');
              expect(rect.right, first.right, reason: 'selector $i right');
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('no control of another page is on a page', (tester) async {
      final pages = {
        AppearancePage.colors: colorsOrder,
        AppearancePage.layout: layoutOrder,
        AppearancePage.shape: shapeOrder,
      };
      for (final MapEntry(key: page, value: own) in pages.entries) {
        tallView(tester);
        await pumpAppearance(
          tester,
          page: page,
          themeMode: 'system',
          settle: false,
        );
        for (final MapEntry(key: other, value: texts) in pages.entries) {
          if (other == page) continue;
          for (final text in texts) {
            if (own.contains(text)) continue;
            expect(find.text(text), findsNothing, reason: '$text on $page');
          }
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the root lists three pages and no controls', (tester) async {
      await pumpAppearance(tester, page: null);
      expect(find.text('Appearance'), findsOneWidget); // the AppBar title
      for (final title in ['Colors', 'Layout', 'Shape']) {
        expect(find.widgetWithText(ListTile, title), findsOneWidget);
      }
      expect(find.byType(AppearanceLooksOption), findsNothing);
      expect(find.byType(ColorSchemeGrid), findsNothing);
      expect(find.byType(NewFeatureTag), findsNothing);
    });

    testWidgets('root rows are tagged only for their pending highlights', (
      tester,
    ) async {
      await pumpAppearance(
        tester,
        page: null,
        highlights: <SetupHighlight>{SetupHighlight.cornerStyle},
      );
      final shape = find.widgetWithText(ListTile, 'Shape');
      expect(
        find.descendant(of: shape, matching: find.byType(NewFeatureTag)),
        findsOneWidget,
      );
      for (final title in ['Colors', 'Layout']) {
        expect(
          find.descendant(
            of: find.widgetWithText(ListTile, title),
            matching: find.byType(NewFeatureTag),
          ),
          findsNothing,
        );
      }
    });

    testWidgets('a hidden option does not tag its root row', (tester) async {
      await pumpAppearance(
        tester,
        page: null,
        highlights: <SetupHighlight>{SetupHighlight.flatAreas},
      );
      expect(find.byType(NewFeatureTag), findsNothing);
    });

    testWidgets('Colors opens on Theme Mode, under the AppBar title', (
      tester,
    ) async {
      tallView(tester);
      await pumpAppearance(tester, themeMode: 'system', settle: false);
      expect(pageText('Mode'), findsNothing);
      expect(pageText('Theme'), findsNothing);
      expect(pageText('Theme Mode'), findsOneWidget);
      expect(find.text('Colors'), findsOneWidget); // the AppBar title
    });

    testWidgets('art shape selectors are visible without expanding', (
      tester,
    ) async {
      tallView(tester);
      await pumpAppearance(tester, page: AppearancePage.shape, settle: false);
      for (final text in [
        l10n.appearanceCoverArtShapeSubLabel,
        l10n.appearanceNpArtShapeLabel,
        l10n.appearanceArtistCardShapeLabel,
        l10n.appearanceCoverArtShapeSub,
        l10n.appearanceArtistCardShapeSub,
      ]) {
        expect(pageText(text), findsOneWidget, reason: text);
      }
      expect(find.text('Artwork Shape'), findsNothing);
      expect(
        l10n.appearanceCornerStyleArtworkNote,
        'Artwork follows the art shapes below.',
      );
    });

    testWidgets('Night schedule is locked off while Night is the style', (
      tester,
    ) async {
      tallView(tester);
      await pumpAppearance(tester, colorStyle: 'night', settle: false);
      final switchTile = tester.widget<SwitchListTile>(
        find.ancestor(
          of: find.text(l10n.appearanceNightScheduleLabel),
          matching: find.byType(SwitchListTile),
        ),
      );
      expect(switchTile.onChanged, isNull);
      expect(
        find.text(l10n.appearanceNightScheduleAlreadyNight),
        findsOneWidget,
      );
    });

    testWidgets('Night schedule explains itself only while off', (
      tester,
    ) async {
      tallView(tester);
      await pumpAppearance(tester, settle: false);
      expect(
        find.textContaining('Switches the color style to Night from'),
        findsOneWidget,
      );
    });

    testWidgets('custom color button is a labelled button', (tester) async {
      tallView(tester);
      final handle = tester.ensureSemantics();
      await pumpAppearance(tester, settle: false);
      expect(
        tester.getSemantics(find.bySemanticsLabel(l10n.appearanceColorCustom)),
        isSemantics(label: l10n.appearanceColorCustom, isButton: true),
      );
      handle.dispose();
    });
  });

  group('shape preview band', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    const bandTop = 56.0;
    const bandHeight = 208.0;

    void phone(WidgetTester tester, {double height = 844}) {
      tester.view.physicalSize = Size(390, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Finder sectionColumn(int i) => find
        .descendant(
          of: find.byType(SliverToBoxAdapter).at(i),
          matching: find.byType(Column),
        )
        .first;

    Finder bandBox() => find
        .descendant(
          of: find.byType(SliverPersistentHeader),
          matching: find.byType(DecoratedBox),
        )
        .first;

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    /// Heading-row top of section [i], measured at scroll 0 from under the band.
    double heading(WidgetTester tester, int i) =>
        tester.getTopLeft(sectionColumn(i)).dy -
        (bandTop + bandHeight) +
        position(tester).pixels;

    Future<void> scrollTo(WidgetTester tester, double offset) async {
      // Clamped like a real scroll: jumpTo alone would pass the extent.
      position(tester)
          .jumpTo(offset.clamp(0.0, position(tester).maxScrollExtent));
      await tester.pump();
      await tester.pump();
    }

    double stageTop(WidgetTester tester, Type stage) =>
        tester.getTopLeft(find.byType(stage)).dy;

    final sectionLabels = <String>[
      l10n.appearanceCornerStyleLabel,
      l10n.appearanceNpArtShapeLabel,
      l10n.appearanceCoverArtShapeSubLabel,
      l10n.appearanceArtistCardShapeLabel,
      l10n.appearanceFlatSurfacesLabel,
    ];
    final stageTypes = <Type>[
      ShapesPreviewStage,
      NowPlayingArtPreviewStage,
      ArtGridPreviewStage,
      ArtGridPreviewStage,
      FlatPreviewStage,
    ];

    Finder dash(int i) => find.byKey(ValueKey<String>('sectionIndicator$i'));

    // The focus node InkWell puts around its child.
    void focusDash(WidgetTester tester, int i) => Focus.of(
      tester.element(
        find.descendant(of: dash(i), matching: find.byType(DecoratedBox)).first,
      ),
    ).requestFocus();

    Future<void> tapDash(WidgetTester tester, int i) async {
      await tester.tap(dash(i));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    for (final height in <double>[844, 700]) {
      testWidgets('every stage is reachable with the dashes at 390x$height', (
        tester,
      ) async {
        phone(tester, height: height);
        await pumpAppearance(tester, page: AppearancePage.shape);
        for (var i = 0; i < 5; i++) {
          await tapDash(tester, i);
          expect(
            find.text(l10n.appearancePreviewLabel(sectionLabels[i])),
            findsOneWidget,
            reason: 'section $i',
          );
          expect(find.byType(stageTypes[i]), findsOneWidget);
          expect(find.text('${i + 1} / 5'), findsOneWidget);
        }
      });
    }

    testWidgets('Layout and Shape (five each) keep dashes at 320 dp', (
      tester,
    ) async {
      for (final (page, count) in <(AppearancePage, int)>[
        (AppearancePage.layout, 5),
        (AppearancePage.shape, 5),
      ]) {
        setAdaptiveTestViewport(tester, const Size(320, 640));
        await pumpAppearance(tester, page: page);
        expect(find.byType(TabBar), findsNothing, reason: page.name);
        expect(dash(count - 1), findsOneWidget, reason: page.name);
        expect(find.text('1 / $count'), findsOneWidget, reason: page.name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('Tab reaches the five dashes and never the stage', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final reached = <Key?>[];
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focus = FocusManager.instance.primaryFocus?.context;
        if (focus?.findAncestorWidgetOfExactType<SliverPersistentHeader>() ==
            null) {
          break;
        }
        Key? ink;
        focus!.visitAncestorElements((e) {
          if (e.widget is! InkResponse) return true;
          ink = e.widget.key;
          return false;
        });
        reached.add(ink);
      }
      expect(reached, <Key>[
        for (var i = 0; i < 5; i++) ValueKey<String>('sectionIndicator$i'),
      ]);
    });

    testWidgets('Enter on a focused dash jumps to its section', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      focusDash(tester, 2);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          l10n.appearancePreviewLabel(l10n.appearanceCoverArtShapeSubLabel),
        ),
        findsOneWidget,
      );
      focusDash(tester, 1);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(l10n.appearancePreviewLabel(l10n.appearanceNpArtShapeLabel)),
        findsOneWidget,
      );
    });

    testWidgets('focusing a dash does not move the page', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await scrollTo(tester, 120);
      focusDash(tester, 3);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(position(tester).pixels, 120);
    });

    testWidgets('pins a frame under the top bar and keeps it out of the list', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final band = tester.getRect(bandBox());
      expect((band.top, band.height), (bandTop, bandHeight));
      final label = 'Preview · ${l10n.appearanceCornerStyleLabel}';
      expect(find.text(label), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SliverToBoxAdapter),
          matching: find.text(label),
        ),
        findsNothing,
      );
      expect(tester.getTopLeft(sectionColumn(0)).dy, bandTop + bandHeight);
      expect(find.byType(ShapesPreviewStage), findsOneWidget);
    });

    testWidgets('semantics: only the label, never the decorative stage', (
      tester,
    ) async {
      phone(tester);
      final handle = tester.ensureSemantics();
      await pumpAppearance(tester, page: AppearancePage.shape);
      expect(
        find.bySemanticsLabel('Preview · ${l10n.appearanceCornerStyleLabel}'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Play'), findsNothing);
      expect(find.bySemanticsLabel('Low Tide'), findsNothing);
      handle.dispose();
    });

    const fade = Duration(milliseconds: 250);

    testWidgets('section swap: the heading on the band line shows its stage', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final rest = stageTop(tester, ShapesPreviewStage);
      // One row short of the heading: still the first section.
      await scrollTo(tester, heading(tester, 1) - 28);
      await tester.pump(fade);
      expect(find.byType(NowPlayingArtPreviewStage), findsNothing);
      expect(stageTop(tester, ShapesPreviewStage), rest, reason: 'no push');
      await scrollTo(tester, heading(tester, 1));
      // A fade, not a push: both stages stay put while the old one fades out.
      expect(find.byType(ShapesPreviewStage), findsOneWidget);
      expect(stageTop(tester, NowPlayingArtPreviewStage), closeTo(rest, 0.5));
      await tester.pump(fade);
      expect(find.byType(ShapesPreviewStage), findsNothing);
      expect(stageTop(tester, NowPlayingArtPreviewStage), closeTo(rest, 0.5));
    });

    testWidgets('the end of the page shows the last section', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await scrollTo(tester, position(tester).maxScrollExtent);
      await tester.pump(fade);
      expect(
        find.text('Preview · ${l10n.appearanceFlatSurfacesLabel}'),
        findsOneWidget,
      );
      expect(find.byType(FlatPreviewStage), findsOneWidget);
    });

    testWidgets('Reduce Motion: the swap is instant', (tester) async {
      phone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpAppearance(tester, page: AppearancePage.shape);
      final rest = stageTop(tester, ShapesPreviewStage);
      await scrollTo(tester, heading(tester, 1));
      expect(find.byType(ShapesPreviewStage), findsNothing);
      expect(stageTop(tester, NowPlayingArtPreviewStage), rest);
    });

    testWidgets('the band absorbs taps on rows scrolled under it', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await scrollTo(tester, heading(tester, 1) - 30);
      // The Corner Style selector has scrolled under the frame.
      final selector = find.byKey(
        const ValueKey<String>('cornerStyleSelector'),
      );
      final rect = tester.getRect(selector);
      expect(rect.bottom, greaterThan(bandTop));
      expect(rect.top, lessThan(bandTop + bandHeight - 20));
      final tap = Offset(
        rect.right - 40,
        (rect.top.clamp(bandTop, double.infinity) + rect.bottom) / 2,
      );
      expect(tap.dy, lessThan(bandTop + bandHeight));
      final before = tester
          .widget<SegmentedButton<NavisCornerStyle>>(selector)
          .selected;
      await tester.tapAt(tap);
      await tester.pump();
      expect(
        tester.widget<SegmentedButton<NavisCornerStyle>>(selector).selected,
        before,
      );
    });

    testWidgets('five dashes: 48 tall hit boxes inside the band, active 2x', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final band = tester.getRect(bandBox());
      final rects = <Rect>[for (var i = 0; i < 5; i++) tester.getRect(dash(i))];
      for (final r in rects) {
        expect(r.height, kMinInteractiveDimension);
        expect(r.bottom, band.bottom);
        expect(band.contains(r.topLeft), isTrue);
      }
      expect(rects[0].width, closeTo(114, 0.5));
      expect(rects[1].width, closeTo(57, 0.5));
      expect(rects[0].left, 16);
      expect(rects[4].right, 374);
      expect(find.text('1 / 5'), findsOneWidget);
    });

    testWidgets('the end of the page reads 5 / 5 on the Flat stage', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await scrollTo(tester, position(tester).maxScrollExtent);
      await tester.pump(fade);
      expect(find.text('5 / 5'), findsOneWidget);
      expect(find.byType(FlatPreviewStage), findsOneWidget);
    });

    testWidgets('tapping a dash scrolls its heading to the band, clamped', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final max = position(tester).maxScrollExtent;
      await tapDash(tester, 1);
      expect(position(tester).pixels, closeTo(heading(tester, 1), 0.5));
      await tapDash(tester, 3);
      expect(
        position(tester).pixels,
        closeTo(heading(tester, 3).clamp(0.0, max), 0.5),
      );
      expect(
        find.text(
          l10n.appearancePreviewLabel(l10n.appearanceArtistCardShapeLabel),
        ),
        findsOneWidget,
      );
      expect(find.text('4 / 5'), findsOneWidget);
    });

    testWidgets('Reduce Motion: a dash jumps at once with no fade', (
      tester,
    ) async {
      phone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpAppearance(tester, page: AppearancePage.shape);
      await tester.tap(dash(1));
      await tester.pump();
      expect(position(tester).pixels, closeTo(heading(tester, 1), 0.5));
      expect(find.byType(ShapesPreviewStage), findsNothing);
      expect(find.byType(NowPlayingArtPreviewStage), findsOneWidget);
    });

    testWidgets('during an animated jump the label only shows the target', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final target = l10n.appearancePreviewLabel(
        l10n.appearanceArtistCardShapeLabel,
      );
      await tester.tap(dash(3));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.textContaining('Preview ·'), findsOneWidget);
        expect(find.text(target), findsOneWidget, reason: 'frame $i');
      }
    });

    testWidgets('a drag after a tap hands the choice back to the scroll', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await tapDash(tester, 3);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(position(tester).pixels, 0);
      expect(find.text('1 / 5'), findsOneWidget);
    });

    testWidgets('a drag that starts in another section never shows its stage', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      final start = tester.getTopLeft(sectionColumn(1)) + const Offset(40, 20);
      final gesture = await tester.startGesture(start);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump();
        expect(find.byType(NowPlayingArtPreviewStage), findsNothing);
      }
      await gesture.up();
    });

    testWidgets('a Flat Surfaces reveal at the end keeps Flat shown', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await scrollTo(tester, position(tester).maxScrollExtent);
      await tester.tap(find.text(l10n.appearanceFlatSurfacesLabel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text(
          l10n.appearancePreviewLabel(l10n.appearanceFlatSurfacesLabel),
        ),
        findsOneWidget,
      );
    });

    testWidgets('semantics: a tab bar of five tabs, one selected', (
      tester,
    ) async {
      phone(tester);
      final handle = tester.ensureSemantics();
      await pumpAppearance(tester, page: AppearancePage.shape);
      for (var i = 0; i < 5; i++) {
        expect(
          tester.getSemantics(dash(i)),
          isSemantics(
            label: sectionLabels[i],
            hint: 'Tab ${i + 1} of 5',
            role: SemanticsRole.tab,
            isButton: true,
            hasSelectedState: true,
            isSelected: i == 0,
            hasTapAction: true,
            hasFocusAction: true,
            isFocusable: true,
          ),
        );
      }
      expect(find.bySemanticsLabel('1 / 5'), findsNothing);
      handle.dispose();
    });

    testWidgets('RTL: the first dash is the rightmost', (tester) async {
      phone(tester);
      await pumpAppearance(
        tester,
        page: AppearancePage.shape,
        textDirection: TextDirection.rtl,
      );
      expect(
        tester.getRect(dash(0)).left,
        greaterThan(tester.getRect(dash(1)).left),
      );
      expect(tester.getRect(dash(0)).right, 374);
    });

    testWidgets('text at 2.0: no overflow, the label and counter clamp', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(
        tester,
        page: AppearancePage.shape,
        textScaler: const TextScaler.linear(2),
      );
      expect(tester.takeException(), isNull);
      final band = tester.getRect(bandBox());
      final counter = tester.getRect(find.text('1 / 5'));
      expect(band.contains(counter.bottomRight), isTrue);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text('1 / 5'),
      );
      expect(paragraph.textScaler, const TextScaler.linear(1.5));
    });

    testWidgets('golden: Light at rest', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await expectLater(
        find.byType(AppearanceSettingsScreen),
        matchesGoldenFile('goldens/appearance_shape_light_rest.png'),
      );
    });

    testWidgets('golden: Dark with Library active', (tester) async {
      phone(tester);
      await pumpAppearance(
        tester,
        page: AppearancePage.shape,
        theme: buildDarkTheme(defaultColorSchemeSeedColor),
      );
      // Library's heading is past this page's end: its dash reaches it.
      await tapDash(tester, 2);
      await expectLater(
        find.byType(AppearanceSettingsScreen),
        matchesGoldenFile('goldens/appearance_shape_dark_sections.png'),
      );
    });

    testWidgets('golden: desktop 1280x800', (tester) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpAppearance(
        tester,
        page: AppearancePage.shape,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 800),
          safePadding: EdgeInsets.zero,
        ),
      );
      await expectLater(
        find.byType(AppearanceSettingsScreen),
        matchesGoldenFile('goldens/appearance_shape_desktop.png'),
      );
    });

    testWidgets('a short body is a plain list without the frame', (
      tester,
    ) async {
      phone(tester, height: 500 + bandTop);
      await pumpAppearance(tester, page: AppearancePage.shape);
      expect(find.byType(SliverPersistentHeader), findsNothing);
      expect(find.byType(ShapesPreviewStage), findsNothing);
      expect(find.text(l10n.appearanceCornerStyleLabel), findsOneWidget);
    });

    testWidgets('ensureVisible on a row under the frame', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape);
      await scrollTo(tester, heading(tester, 1) + 60);
      await tester.ensureVisible(find.text(l10n.appearanceNpArtShapeLabel));
      await tester.pump();
      final top = tester.getTopLeft(find.text(l10n.appearanceNpArtShapeLabel));
      // Recorded risk: Flutter's reveal ignores pinned headers when this fails.
      expect(top.dy, greaterThanOrEqualTo(bandTop + bandHeight));
    });
  });

  group('appearance switches', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    Future<void> reveal(WidgetTester tester, Finder finder) async {
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(finder);
      await tester.pump();
    }

    Future<void> scrollTo(WidgetTester tester, Finder finder) =>
        tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find.byType(Scrollable).first,
        );

    testWidgets('OLED switch is hidden outside Auto', (tester) async {
      await pumpAppearance(tester);
      expect(find.text(l10n.appearanceOledForAutoLabel), findsNothing);
    });

    testWidgets('OLED switch saves in Auto', (tester) async {
      final container = await pumpAppearance(tester, themeMode: 'system');
      final finder = find.text(l10n.appearanceOledForAutoLabel);
      expect(finder, findsOneWidget);
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 100));
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.oledForAuto, isTrue);
    });

    testWidgets('Auto source choice is hidden outside Auto', (tester) async {
      await pumpAppearance(tester);
      expect(find.text(l10n.appearanceAutoSourceDevice), findsNothing);
      expect(find.text(l10n.appearanceAutoSourceSchedule), findsNothing);
    });

    testWidgets('Auto source defaults to Follow Device without a window', (
      tester,
    ) async {
      await pumpAppearance(tester, themeMode: 'system');
      final choice = tester.widget<SegmentedButton<String>>(
        find.byKey(const ValueKey<String>('autoThemeSourceChoice')),
      );
      expect(choice.selected, {'device'});
      expect(find.byType(ActionChip), findsNothing);
    });

    testWidgets('choosing Scheduled saves the source', (tester) async {
      final container = await pumpAppearance(tester, themeMode: 'system');
      await tester.tap(find.text(l10n.appearanceAutoSourceSchedule));
      await tester.pump(const Duration(milliseconds: 100));
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.autoThemeSource, 'schedule');
      expect(settings?.themeMode, 'dark', reason: 'only the source changes');
    });

    testWidgets('Scheduled shows the dark window and its pickers', (
      tester,
    ) async {
      final container = await pumpAppearance(
        tester,
        themeMode: 'system',
        autoThemeSource: 'schedule',
      );
      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.byIcon(Icons.bedtime_outlined), findsOneWidget);
      expect(find.textContaining('Dark from'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Dark starts at ')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Dark ends at ')), findsOneWidget);
      await tester.tap(find.byType(ActionChip).first);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 100));
      final fields = find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '9'); // 12-hour picker, PM kept
      await tester.enterText(fields.at(1), '15');
      await tester.tap(find.text('OK'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.autoDarkStartMinutes, 21 * 60 + 15);
      expect(settings?.autoDarkEndMinutes, 420);
      await releasePage(tester, container);
    });

    testWidgets('the preview follows the schedule window as the clock moves', (
      tester,
    ) async {
      var clock = DateTime(2026, 10, 8, 12);
      final container = await pumpAppearance(
        tester,
        themeMode: 'system',
        autoThemeSource: 'schedule',
        now: () => clock,
      );
      Brightness shown() => tester
          .widget<ColorStyleOption>(find.byType(ColorStyleOption))
          .brightness;
      expect(shown(), Brightness.light);
      clock = DateTime(2026, 10, 8, 23);
      // The provider's own boundary timer re-arms (at most) every 15 minutes.
      await tester.pump(const Duration(minutes: 16));
      expect(shown(), Brightness.dark);
      expect(container.read(effectiveDarkProvider), isTrue);
      await releasePage(tester, container);
    });

    testWidgets('equal dark times say it is never dark', (tester) async {
      final container = await pumpAppearance(
        tester,
        themeMode: 'system',
        autoThemeSource: 'schedule',
        autoDarkStartMinutes: 600,
        autoDarkEndMinutes: 600,
      );
      expect(find.text(l10n.appearanceAutoDarkNever), findsOneWidget);
      expect(find.textContaining('Dark from'), findsNothing);
      await releasePage(tester, container);
    });

    group('Auto presets', () {
      const looks = <AppearanceLook>[
        AppearanceLook(
          id: 'a',
          name: 'Morning',
          snapshot: AppearanceSnapshot(colorStyle: 'pastel'),
        ),
        AppearanceLook(
          id: 'b',
          name: 'Evening',
          snapshot: AppearanceSnapshot(colorStyle: 'immersive'),
        ),
      ];
      final switchTile = find.byKey(const ValueKey<String>('autoLooksSwitch'));
      Finder dropdown(String key) =>
          find.byKey(ValueKey<String>('auto${key}LookDropdown'));
      // The row's current choice; '' is None.
      String shown(WidgetTester tester, String key) =>
          tester.widget<SettingsChoiceRow<String>>(dropdown(key)).current;

      testWidgets('is hidden outside Auto', (tester) async {
        await pumpAppearance(tester, looks: looks);
        expect(switchTile, findsNothing);
      });

      testWidgets('is disabled until a preset is saved', (tester) async {
        await pumpAppearance(tester, themeMode: 'system', noSavedLooks: true);
        expect(find.text(l10n.appearanceAutoLooksLabel), findsOneWidget);
        expect(find.text(l10n.appearanceAutoLooksSaveFirst), findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchTile).onChanged, isNull);
        expect(dropdown('Light'), findsNothing);
      });

      testWidgets('the switch saves and reveals both Look rows', (
        tester,
      ) async {
        final container = await pumpAppearance(
          tester,
          themeMode: 'system',
          looks: looks,
        );
        expect(find.text(l10n.appearanceAutoLooksSaveFirst), findsNothing);
        expect(dropdown('Light'), findsNothing);
        await tester.tap(switchTile);
        await tester.pump(const Duration(milliseconds: 100));
        final settings = await tester.runAsync(
          container.read(navisDatabaseProvider).appSettingsDao.getSettings,
        );
        expect(settings?.autoLooksEnabled, isTrue);
        expect(settings?.themeMode, 'dark', reason: 'only the switch changes');
      });

      testWidgets(
        'rows open a sheet of the Looks and None, and save a choice',
        (tester) async {
          final container = await pumpAppearance(
            tester,
            themeMode: 'system',
            looks: looks,
            autoLooksEnabled: true,
          );
          expect(find.text(l10n.appearanceAutoLooksLight), findsWidgets);
          expect(find.text(l10n.appearanceAutoLooksDark), findsWidgets);
          expect(shown(tester, 'Light'), '');
          expect(find.byType(DropdownButtonFormField<String?>), findsNothing);
          await tester.tap(dropdown('Dark'));
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.text('Morning'), findsWidgets);
          expect(find.text(l10n.appearanceAutoLooksNone), findsWidgets);
          await tester.tap(find.text('Evening').last);
          await tester.pump(const Duration(milliseconds: 500));
          final settings = await tester.runAsync(
            container.read(navisDatabaseProvider).appSettingsDao.getSettings,
          );
          expect(settings?.autoDarkLookId, 'b');
          expect(settings?.autoLightLookId, isNull);
        },
      );

      testWidgets('a deleted Look shows None while the switch stays on', (
        tester,
      ) async {
        await pumpAppearance(
          tester,
          themeMode: 'system',
          looks: looks,
          autoLooksEnabled: true,
          autoLightLookId: 'a',
          autoDarkLookId: 'gone',
        );
        expect(shown(tester, 'Light'), 'a');
        expect(shown(tester, 'Dark'), '');
        expect(tester.widget<SwitchListTile>(switchTile).value, isTrue);
      });
    });

    testWidgets('Night schedule switch saves', (tester) async {
      final container = await pumpAppearance(tester);
      final finder = pageText(l10n.appearanceNightScheduleLabel);
      await reveal(tester, finder);
      expect(find.byIcon(Icons.bedtime_outlined), findsNothing);
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 100));
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.nightScheduleEnabled, isTrue);
    });

    testWidgets('enabled schedule shows one row of time pills', (tester) async {
      await pumpAppearance(tester, nightScheduleEnabled: true);
      await reveal(tester, find.byIcon(Icons.bedtime_outlined));
      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.byIcon(Icons.arrow_forward), findsOneWidget);
      final start = find.byType(ActionChip).first;
      final end = find.byType(ActionChip).last;
      expect(
        tester.getCenter(start).dy,
        moreOrLessEquals(tester.getCenter(end).dy),
      );
      expect(find.text(l10n.appearanceNightScheduleSameTimes), findsNothing);
    });

    testWidgets('time pills open the picker', (tester) async {
      await pumpAppearance(tester, nightScheduleEnabled: true);
      await reveal(tester, find.byIcon(Icons.bedtime_outlined));
      expect(find.bySemanticsLabel(RegExp('^Starts at ')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Ends at ')), findsOneWidget);
      await tester.tap(find.byType(ActionChip).first);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TimePickerDialog), findsOneWidget);
    });

    testWidgets('dependent options are inset as sub-options', (tester) async {
      await pumpAppearance(
        tester,
        themeMode: 'system',
        nightScheduleEnabled: true,
      );
      final oled = tester.getTopLeft(pageText(l10n.appearanceOledForAutoLabel));
      final modeSwitch = tester.getTopLeft(
        pageText(l10n.appearanceColorStyleLabel),
      );
      expect(oled.dx, greaterThan(modeSwitch.dx + 8));
      // Sections build as they scroll near, so the schedule is read last.
      await reveal(tester, find.byIcon(Icons.bedtime_outlined));
      final parent = tester.getTopLeft(
        pageText(l10n.appearanceNightScheduleLabel),
      );
      final pill = tester.getTopLeft(find.byType(ActionChip).first);
      final icon = tester.getTopLeft(find.byIcon(Icons.bedtime_outlined));
      expect(icon.dx, greaterThanOrEqualTo(32));
      expect(pill.dx, greaterThan(icon.dx));
      expect(parent.dx, lessThan(icon.dx));
    });

    testWidgets('accent section uses the Accent Color header', (tester) async {
      await pumpAppearance(tester);
      expect(l10n.appearanceColorSchemeLabel, 'Accent Color');
      await reveal(tester, pageText('Accent Color'));
      expect(pageText('Accent Color'), findsOneWidget);
      expect(find.text('Color Scheme'), findsNothing);
    });

    testWidgets('equal start and end show the helper text', (tester) async {
      await pumpAppearance(
        tester,
        nightScheduleEnabled: true,
        nightStartMinutes: 600,
        nightEndMinutes: 600,
      );
      await reveal(tester, find.text(l10n.appearanceNightScheduleSameTimes));
      expect(find.text(l10n.appearanceNightScheduleSameTimes), findsOneWidget);
    });

    testWidgets('Flat Surfaces switch saves', (tester) async {
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.shape,
      );
      final finder = pageText(l10n.appearanceFlatSurfacesLabel);
      await reveal(tester, finder);
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 100));
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.flatSurfaces, isTrue);
    });

    group('Flat areas', () {
      final areaLabels = <String>[
        l10n.appearanceFlatAreaSurfacesLabel,
        l10n.appearanceFlatAreaNowPlayingLabel,
        l10n.appearanceFlatAreaArtworkTextLabel,
      ];

      // "Now Playing" is also the section heading once that is built.
      Finder areaText(String label) =>
          label == l10n.appearanceFlatAreaNowPlayingLabel
          ? find.descendant(
              of: find.byKey(const ValueKey<String>('flatAreaNowPlaying')),
              matching: find.text(label),
            )
          // The frame's Flat stage repeats these captions: rows only.
          : find.descendant(
              of: find.byType(SliverToBoxAdapter),
              matching: find.text(label),
            );

      testWidgets('stay hidden until Flat Surfaces is on', (tester) async {
        await pumpAppearance(tester, page: AppearancePage.shape);
        for (final label in areaLabels) {
          expect(find.text(label), findsNothing, reason: label);
        }
      });

      testWidgets('reveal under the Flat Surfaces switch', (tester) async {
        await pumpAppearance(
          tester,
          page: AppearancePage.shape,
          flatSurfaces: true,
        );
        await reveal(tester, pageText(l10n.appearanceFlatSurfacesLabel));
        final tops = <double>[
          tester.getTopLeft(pageText(l10n.appearanceFlatSurfacesLabel)).dy,
          for (final label in areaLabels) tester.getTopLeft(areaText(label)).dy,
        ];
        for (var i = 1; i < tops.length; i++) {
          expect(tops[i], greaterThan(tops[i - 1]));
        }
        // Sub-options are inset from their parent.
        expect(
          tester.getTopLeft(areaText(areaLabels.first)).dx,
          greaterThan(
            tester.getTopLeft(pageText(l10n.appearanceFlatSurfacesLabel)).dx,
          ),
        );
      });

      for (final entry in <(String, FlatAreas)>[
        (
          l10n.appearanceFlatAreaSurfacesLabel,
          const FlatAreas(surfaces: false),
        ),
        (
          l10n.appearanceFlatAreaNowPlayingLabel,
          const FlatAreas(nowPlaying: false),
        ),
        (
          l10n.appearanceFlatAreaArtworkTextLabel,
          const FlatAreas(artworkText: false),
        ),
      ]) {
        testWidgets('${entry.$1} switch saves its bit', (tester) async {
          final container = await pumpAppearance(
            tester,
            page: AppearancePage.shape,
            flatSurfaces: true,
          );
          final finder = areaText(entry.$1);
          await reveal(tester, finder);
          await tester.tap(finder);
          await tester.pump(const Duration(milliseconds: 100));
          final settings = await tester.runAsync(
            container.read(navisDatabaseProvider).appSettingsDao.getSettings,
          );
          expect(settings?.flatAreas, entry.$2.bits);
        });
      }

      for (final entry in <(String, FlatAreas, bool)>[
        ('shows', const FlatAreas(), true),
        ('hides', const FlatAreas(nowPlaying: false), false),
      ]) {
        testWidgets('the OLED note ${entry.$1} with the Now Playing area', (
          tester,
        ) async {
          await pumpAppearance(
            tester,
            page: AppearancePage.layout,
            themeMode: 'oled',
            flatSurfaces: true,
            flatAreas: entry.$2,
          );
          final note = find.text(
            l10n.appearanceNowPlayingBackgroundOledFlatNote,
          );
          if (entry.$3) {
            await reveal(tester, note);
            expect(note, findsOneWidget);
          } else {
            await reveal(
              tester,
              find.text(l10n.appearanceNowPlayingBackgroundLabel),
            );
            expect(note, findsNothing);
          }
        });
      }

      testWidgets('turning every area off stays valid', (tester) async {
        await pumpAppearance(
          tester,
          page: AppearancePage.shape,
          flatSurfaces: true,
          flatAreas: const FlatAreas(
            surfaces: false,
            nowPlaying: false,
            artworkText: false,
          ),
        );
        for (final label in areaLabels) {
          await reveal(tester, areaText(label));
          expect(
            tester
                .widget<SwitchListTile>(
                  find.ancestor(
                    of: areaText(label),
                    matching: find.byType(SwitchListTile),
                  ),
                )
                .value,
            isFalse,
            reason: label,
          );
        }
        expect(tester.takeException(), isNull);
      });
    });

    group('Album Art Shade', () {
      final shadeKey = find.byKey(
        const ValueKey<String>('albumArtShadeSwitch'),
      );
      final coverKey = find.byKey(
        const ValueKey<String>('albumArtCoverColorSwitch'),
      );
      SwitchListTile switchOf(WidgetTester tester, Finder finder) =>
          tester.widget(finder);
      Future<AppSettingsTableData?> saved(
        WidgetTester tester,
        ProviderContainer container,
      ) async {
        final dao = container.read(navisDatabaseProvider).appSettingsDao;
        return await tester.runAsync<AppSettingsTableData?>(dao.getSettings);
      }

      testWidgets('sits after Dynamic Album Color and saves', (tester) async {
        final container = await pumpAppearance(tester);
        await reveal(tester, find.text(l10n.appearanceAlbumArtShadeLabel));
        expect(find.text(l10n.appearanceAlbumArtShadeSub), findsOneWidget);
        expect(find.text(l10n.appearanceAlbumArtShadeFlatNote), findsNothing);
        expect(switchOf(tester, shadeKey).onChanged, isNotNull);
        await tester.tap(shadeKey);
        await tester.pump(const Duration(milliseconds: 100));
        final settings = await saved(tester, container);
        expect(settings?.albumArtShade, isTrue);
        expect(settings?.albumArtColoredShade, isFalse);
      });

      testWidgets('Use Cover Color is hidden while Shade is off', (
        tester,
      ) async {
        await pumpAppearance(tester);
        await reveal(tester, find.text(l10n.appearanceAlbumArtShadeLabel));
        expect(coverKey, findsNothing);
        expect(find.text(l10n.appearanceAlbumArtCoverColorLabel), findsNothing);
      });

      testWidgets('Use Cover Color appears while Shade is on', (tester) async {
        await pumpAppearance(tester, albumArtShade: true);
        await reveal(tester, find.text(l10n.appearanceAlbumArtShadeLabel));
        await tester.pump(const Duration(milliseconds: 300));
        expect(coverKey, findsOneWidget);
        expect(find.text(l10n.appearanceAlbumArtCoverColorSub), findsOneWidget);
        expect(switchOf(tester, coverKey).value, isFalse);
        expect(switchOf(tester, coverKey).onChanged, isNotNull);
      });

      testWidgets('Use Cover Color saves independently of Shade', (
        tester,
      ) async {
        final container = await pumpAppearance(tester, albumArtShade: true);
        await reveal(tester, find.text(l10n.appearanceAlbumArtShadeLabel));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(coverKey);
        await tester.tap(coverKey);
        await tester.pump(const Duration(milliseconds: 100));
        final settings = await saved(tester, container);
        expect(settings?.albumArtColoredShade, isTrue);
        expect(settings?.albumArtShade, isFalse);
      });

      testWidgets('both are disabled with a note under Flat text over art', (
        tester,
      ) async {
        await pumpAppearance(
          tester,
          flatSurfaces: true,
          albumArtShade: true,
          albumArtColoredShade: true,
        );
        await reveal(tester, find.text(l10n.appearanceAlbumArtShadeLabel));
        await tester.pump(const Duration(milliseconds: 300));
        expect(switchOf(tester, shadeKey).onChanged, isNull);
        expect(switchOf(tester, shadeKey).value, isTrue);
        expect(switchOf(tester, coverKey).onChanged, isNull);
        expect(switchOf(tester, coverKey).value, isTrue);
        expect(find.text(l10n.appearanceAlbumArtShadeFlatNote), findsOneWidget);
      });

      testWidgets('stays enabled when Flat leaves text over artwork alone', (
        tester,
      ) async {
        await pumpAppearance(
          tester,
          flatSurfaces: true,
          flatAreas: const FlatAreas(artworkText: false),
          albumArtShade: true,
        );
        await reveal(tester, find.text(l10n.appearanceAlbumArtShadeLabel));
        await tester.pump(const Duration(milliseconds: 300));
        expect(switchOf(tester, shadeKey).onChanged, isNotNull);
        expect(switchOf(tester, coverKey).onChanged, isNotNull);
      });
    });

    // The provider is overridden with defaults (Rounded), so only the
    // changes away from Rounded fire a selection.
    for (final style in <NavisCornerStyle>[
      NavisCornerStyle.soft,
      NavisCornerStyle.square,
    ]) {
      testWidgets('Corner Style ${style.name} saves', (tester) async {
        final container = await pumpAppearance(
          tester,
          page: AppearancePage.shape,
        );
        final selector = find.byKey(
          const ValueKey<String>('cornerStyleSelector'),
        );
        await scrollTo(tester, selector);
        expect(
          find.textContaining(l10n.appearanceCornerStyleArtworkNote),
          findsOneWidget,
        );
        expect(
          find.textContaining(l10n.appearanceCornerStyleRoundedSub),
          findsOneWidget,
        );
        final choice = find.descendant(
          of: selector,
          matching: find.text(
            style == NavisCornerStyle.soft
                ? l10n.appearanceCornerStyleSoft
                : l10n.appearanceCornerStyleSquare,
          ),
        );
        await tester.ensureVisible(choice);
        await tester.pump();
        await tester.tap(choice);
        await tester.pump(const Duration(milliseconds: 100));
        final settings = await tester.runAsync(
          container.read(navisDatabaseProvider).appSettingsDao.getSettings,
        );
        expect(settings?.cornerStyle, style.name);
      });
    }

    for (final look in NowPlayingBackground.values) {
      testWidgets('Now Playing Background describes ${look.name}', (
        tester,
      ) async {
        final descriptions = <NowPlayingBackground, String>{
          NowPlayingBackground.tinted:
              l10n.appearanceNowPlayingBackgroundTintedSub,
          NowPlayingBackground.artwork:
              l10n.appearanceNowPlayingBackgroundArtworkSub,
          NowPlayingBackground.plain:
              l10n.appearanceNowPlayingBackgroundPlainSub,
        };
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          nowPlayingBackground: look,
        );
        await scrollTo(
          tester,
          find.byKey(const ValueKey<String>('nowPlayingBackgroundSelector')),
        );
        for (final entry in descriptions.entries) {
          expect(
            find.text(entry.value),
            entry.key == look ? findsOneWidget : findsNothing,
          );
        }
      });
    }

    testWidgets('Now Playing Background saves the chosen look', (tester) async {
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
      );
      await scrollTo(
        tester,
        find.byKey(const ValueKey<String>('nowPlayingBackgroundSelector')),
      );
      final artwork = find.descendant(
        of: find.byKey(const ValueKey<String>('nowPlayingBackgroundSelector')),
        matching: find.text(l10n.appearanceNowPlayingBackgroundArtwork),
      );
      await tester.ensureVisible(artwork);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(artwork);
      await tester.pump(const Duration(milliseconds: 100));
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.nowPlayingBackground, 'artwork');
    });

    testWidgets('Now Playing has no Queue and Menus settings (G4)', (
      tester,
    ) async {
      await pumpAppearance(tester, page: AppearancePage.layout);
      await scrollTo(
        tester,
        find.byKey(const ValueKey<String>('nowPlayingBackgroundSelector')),
      );
      for (final key in const [
        'customizeQueueMenusSwitch',
        'queueBackgroundSelector',
        'menuBackgroundSelector',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsNothing, reason: key);
      }
      expect(find.text('Customize Queue and Menus'), findsNothing);
    });

    testWidgets('Density sits beside Artwork Size, not in Home Sections', (
      tester,
    ) async {
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
      );
      final selector = find.byKey(const ValueKey<String>('densitySelector'));
      await scrollTo(tester, selector);
      expect(pageText(l10n.appearanceDensityLabel), findsOneWidget);
      expect(find.text(l10n.appearanceDensitySub), findsOneWidget);
      expect(find.text('Home Density'), findsNothing);
      // The 800x600 view is a tablet: the Mini Player Style row also has a
      // Compact segment, so look inside the density selector.
      final compact = find.descendant(
        of: selector,
        matching: find.text(l10n.appearanceDensityCompact),
      );
      await tester.ensureVisible(compact);
      await tester.pump();
      await tester.tap(compact);
      await tester.pump(const Duration(milliseconds: 100));
      final settings = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(settings?.homeDensity, NavisDensity.compact.storageKey);
      expect(NowPlayingBackground.values, hasLength(3));
    });

    group('New tags', () {
      void tallView(WidgetTester tester) {
        tester.view.physicalSize = const Size(800, 3200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }

      /// Pumps [page] with the 1.5.0 highlights and returns the tagged labels.
      Future<void> expectTagged(
        WidgetTester tester,
        AppearancePage page,
        List<String> labels,
      ) async {
        tallView(tester);
        await pumpAppearance(
          tester,
          page: page,
          themeMode: 'system',
          flatSurfaces: true,
          highlights: setupHighlightsFor('1.5.0'),
          settle: false,
        );
        expect(find.byType(NewFeatureTag), findsNWidgets(labels.length));
        for (final label in labels) {
          final row = find.ancestor(
            of: find.text(label),
            matching: find.byType(Row),
          );
          expect(
            find.descendant(
              of: row.first,
              matching: find.byType(NewFeatureTag),
            ),
            findsOneWidget,
            reason: label,
          );
        }
      }

      testWidgets('Colors marks its pending options', (tester) async {
        await expectTagged(tester, AppearancePage.colors, <String>[
          l10n.appearanceLooksLabel,
          l10n.appearanceColorStyleLabel,
          l10n.appearanceColorTuningLabel,
          l10n.appearanceOledForAutoLabel,
          l10n.appearanceNightScheduleLabel,
          l10n.appearanceAlbumArtShadeLabel,
        ]);
      });

      testWidgets('Layout marks its pending option', (tester) async {
        await expectTagged(tester, AppearancePage.layout, <String>[
          l10n.appearanceNowPlayingBackgroundLabel,
        ]);
      });

      testWidgets('Shape marks its pending options', (tester) async {
        await expectTagged(tester, AppearancePage.shape, <String>[
          l10n.appearanceFlatSurfacesLabel,
          l10n.appearanceFlatAreaSurfacesLabel,
          l10n.appearanceCornerStyleLabel,
        ]);
      });

      testWidgets('only the pending ones', (tester) async {
        tallView(tester);
        await pumpAppearance(
          tester,
          page: AppearancePage.shape,
          highlights: <SetupHighlight>{
            SetupHighlight.cornerStyle,
            SetupHighlight.nowPlayingBackground,
          },
          settle: false,
        );
        expect(find.byType(NewFeatureTag), findsOneWidget);
      });

      testWidgets('clear per option once shown', (tester) async {
        for (final page in AppearancePage.values) {
          tallView(tester);
          await pumpAppearance(
            tester,
            page: page,
            themeMode: 'system',
            flatSurfaces: true,
            highlights: setupHighlightsFor('1.5.0'),
            settle: false,
          );
          await tester.pump();
          await tester.pumpWidget(const SizedBox());
        }
        expect(seenOptions.toSet(), setupHighlightsFor('1.5.0'));
        expect(seenOptions, hasLength(setupHighlightsFor('1.5.0').length));
      });

      testWidgets('hidden OLED option is never marked', (tester) async {
        tallView(tester);
        await pumpAppearance(
          tester,
          highlights: <SetupHighlight>{SetupHighlight.oledForAuto},
          settle: false,
        );
        await tester.pump();
        expect(seenOptions, isEmpty);
      });

      testWidgets('hidden Flat areas are never marked', (tester) async {
        tallView(tester);
        await pumpAppearance(
          tester,
          page: AppearancePage.shape,
          highlights: <SetupHighlight>{SetupHighlight.flatAreas},
          settle: false,
        );
        await tester.pump();
        expect(find.byType(NewFeatureTag), findsNothing);
        expect(seenOptions, isEmpty);
      });

      testWidgets('options outside the viewport stay unmarked', (tester) async {
        tester.view.physicalSize = const Size(800, 300);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pumpAppearance(
          tester,
          highlights: <SetupHighlight>{SetupHighlight.albumArtShade},
          settle: false,
        );
        await tester.pump();
        expect(seenOptions, isEmpty);
      });

      testWidgets('stay for the visit once seen, and are gone on the next', (
        tester,
      ) async {
        tallView(tester);
        final container = await pumpAppearance(
          tester,
          highlights: <SetupHighlight>{
            SetupHighlight.colorTuning,
            SetupHighlight.nightSchedule,
          },
          clearWhenSeen: true,
          settle: false,
        );
        await tester.pump();
        expect(seenOptions, hasLength(2));
        expect(container.read(pendingSetupHighlightsProvider), isEmpty);
        expect(find.byType(NewFeatureTag), findsNWidgets(2));

        // A new visit starts from what is still pending: nothing.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const AppearanceSettingsScreen(page: AppearancePage.colors),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(NewFeatureTag), findsNothing);
      });

      testWidgets('absent when nothing is pending', (tester) async {
        tallView(tester);
        await pumpAppearance(tester, themeMode: 'system', settle: false);
        expect(find.byType(NewFeatureTag), findsNothing);
      });
    });
  });
  group('desktop wording on the Layout page (#1397)', () {
    const note = 'Applies to Now Playing in a wide window.';
    for (final desktop in [true, false]) {
      testWidgets('${desktop ? 'desktop' : 'phone'}: notes and Mini Player '
          'Shape name', (tester) async {
        debugDesktopRuntimeOverride = desktop;
        addTearDown(() => debugDesktopRuntimeOverride = null);
        final size = desktop ? const Size(1280, 4000) : const Size(390, 4000);
        setAdaptiveTestViewport(tester, size);
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
        );
        // One note on Now Playing Layout, one on Lyrics Style (desktop only).
        expect(
          find.textContaining(note, findRichText: true),
          desktop ? findsNWidgets(2) : findsNothing,
        );
        expect(
          find.text('Mini Player Shape'),
          desktop ? findsWidgets : findsNothing,
        );
        expect(
          find.text('Floating Shape'),
          desktop ? findsNothing : findsWidgets,
        );
      });
    }
  });

  group('Now Playing Layout row', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final selector = find.byKey(
      const ValueKey<String>('nowPlayingLayoutSelector'),
    );

    Finder tile(String v) =>
        find.byKey(ValueKey<String>('nowPlayingLayout-$v'));
    const order = ['classic', 'coverFirst', 'upNext'];

    Future<void> tapAndRead(
      WidgetTester tester,
      String v,
      String expected, {
      Size size = const Size(390, 1800),
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
      );
      expect(tile(v), findsOneWidget);
      await tester.ensureVisible(tile(v));
      await tester.tap(tile(v));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final stored = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(stored!.nowPlayingLayout, expected);
    }

    testWidgets('a phone shows two radio tiles, Classic selected', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1800));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(find.text(l10n.appearanceNowPlayingLayoutLabel), findsOneWidget);
      expect(selector, findsOneWidget);
      final tiles = find.descendant(
        of: selector,
        matching: find.byType(RadioListTile<String>),
      );
      expect(
        tester
            .widgetList<RadioListTile<String>>(tiles)
            .map((t) => t.value)
            .toList(),
        ['classic', 'coverFirst'],
      );
      expect(tester.widget<RadioGroup<String>>(selector).groupValue, 'classic');
    });

    for (final (name, size) in [
      ('a tablet', const Size(834, 1800)),
      ('the desktop', const Size(1400, 1800)),
    ]) {
      testWidgets('$name shows three radio tiles in order', (tester) async {
        setAdaptiveTestViewport(tester, size);
        await pumpAppearance(tester, page: AppearancePage.layout);
        final tiles = find.descendant(
          of: selector,
          matching: find.byType(RadioListTile<String>),
        );
        expect(
          tester
              .widgetList<RadioListTile<String>>(tiles)
              .map((t) => t.value)
              .toList(),
          order,
        );
      });
    }

    testWidgets('tapping Modern writes coverFirst', (tester) async {
      await tapAndRead(tester, 'coverFirst', 'coverFirst');
    });

    testWidgets("tapping Up Next writes upNext", (tester) async {
      await tapAndRead(tester, 'upNext', 'upNext', size: const Size(834, 1800));
    });

    testWidgets('a stored upNext is selected, its sub is on its own tile', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(834, 1800));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        nowPlayingLayout: 'upNext',
      );
      expect(selector, findsOneWidget);
      expect(tester.widget<RadioGroup<String>>(selector).groupValue, 'upNext');
      expect(
        find.descendant(
          of: tile('upNext'),
          matching: find.text(l10n.appearanceNowPlayingLayoutUpNextSub),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a stored upNext on a phone shows Modern selected', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1800));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        nowPlayingLayout: 'upNext',
      );
      expect(tile('upNext'), findsNothing);
      expect(
        tester.widget<RadioGroup<String>>(selector).groupValue,
        'coverFirst',
      );
    });

    testWidgets('a stored upNext on a 744x1133 tablet shows Modern '
        'selected (the screen renders the phone body there)', (tester) async {
      setAdaptiveTestViewport(tester, const Size(744, 1133));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        nowPlayingLayout: 'upNext',
      );
      expect(tile('upNext'), findsNothing);
      expect(
        tester.widget<RadioGroup<String>>(selector).groupValue,
        'coverFirst',
      );
    });

    testWidgets('a stored justTheMusic (retired) shows Modern selected', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1800));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        nowPlayingLayout: 'justTheMusic',
      );
      expect(tile('justTheMusic'), findsNothing);
      expect(
        tester.widget<RadioGroup<String>>(selector).groupValue,
        'coverFirst',
      );
    });

    for (final scale in <double>[1.3, 2.0]) {
      testWidgets('320 wide at text $scale: every title is whole', (
        tester,
      ) async {
        await tester.runAsync(
          (FontLoader(
            'TestInter',
          )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
        );
        setAdaptiveTestViewport(tester, const Size(320, 1800));
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          textScaler: TextScaler.linear(scale),
          theme: ThemeData(fontFamily: 'TestInter'),
        );
        expect(tester.takeException(), isNull);
        final titles = <String>[
          l10n.appearanceNowPlayingLayoutClassic,
          l10n.appearanceNowPlayingLayoutModern,
        ];
        // A phone has no Cover with What's Next (QU1).
        for (final (i, v) in order.where((v) => v != 'upNext').indexed) {
          final title = find.descendant(
            of: tile(v),
            matching: find.text(titles[i]),
          );
          expect(title, findsOneWidget, reason: v);
          await tester.ensureVisible(title);
          final paragraph = tester.renderObject<RenderParagraph>(title);
          // A long title wraps to more lines; it is never cut or ellipsized.
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '"${titles[i]}" is cut',
          );
          expect(paragraph.maxLines, isNull, reason: titles[i]);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'desktop Layout shows the Now Playing Layout row with desktop subs',
      (tester) async {
        debugDesktopRuntimeOverride = true;
        setAdaptiveTestViewport(tester, const Size(1280, 1400));
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: true,
            viewportSize: const Size(1280, 1400),
            safePadding: EdgeInsets.zero,
          ),
        );
        expect(selector, findsOneWidget);
        expect(find.text('Cover beside the controls.'), findsOneWidget);
        expect(
          find.text('A big centred cover with the controls beneath.'),
          findsOneWidget,
        );
        expect(
          find.text('Looks best with Background set to Artwork.'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Classic, with the next songs beside it on wide windows and '
            'under the controls otherwise.',
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('Title Alignment row', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final selector = find.byKey(
      const ValueKey<String>('nowPlayingTitleAlignSelector'),
    );

    testWidgets('sits under the layout list; tapping Left writes start', (
      tester,
    ) async {
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
      );
      expect(find.text(l10n.appearanceNowPlayingTitleAlign), findsOneWidget);
      final button = tester.widget<SegmentedButton<String>>(selector);
      expect(button.segments.map((s) => s.value), ['center', 'start']);
      expect(button.selected, {'center'});
      expect(
        tester.getTopLeft(selector).dy,
        greaterThan(
          tester
              .getBottomLeft(
                find.byKey(const ValueKey<String>('nowPlayingLayoutSelector')),
              )
              .dy,
        ),
      );
      await tester.tap(
        find.descendant(
          of: selector,
          matching: find.text(l10n.appearanceNowPlayingTitleAlignStart),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final stored = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(stored!.nowPlayingTitleAlign, 'start');
    });
  });

  group('Full Cover rows (#1380)', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final fullCover = find.byKey(
      const ValueKey<String>('nowPlayingFullCoverSwitch'),
    );
    final effect = find.byKey(
      const ValueKey<String>('nowPlayingCardEffectSelector'),
    );
    final pushDown = find.byKey(
      const ValueKey<String>('nowPlayingPushStatusBarSwitch'),
    );

    testWidgets('only the Modern layout shows them', (tester) async {
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(fullCover, findsNothing);
      expect(effect, findsNothing);
      expect(pushDown, findsNothing);
    });

    testWidgets('Full Cover and Push Status Bar Down write their own '
        'settings; Card Effect waits for Full Cover', (tester) async {
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        nowPlayingLayout: 'coverFirst',
      );
      expect(find.text(l10n.appearanceNowPlayingFullCoverLabel), findsOne);
      expect(find.text(l10n.appearanceNowPlayingPushStatusBarLabel), findsOne);
      expect(effect, findsNothing);
      for (final toggle in [fullCover, pushDown]) {
        await tester.tap(toggle);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      final stored = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(stored!.nowPlayingFullCover, isTrue);
      expect(stored.nowPlayingPushStatusBar, isTrue);
      expect(stored.nowPlayingCardEffect, 'shadow');
    });

    testWidgets('Card Effect is off under Flat Now Playing and keeps its '
        'stored value (#1880)', (tester) async {
      for (final (flat, nowPlaying) in const <(bool, bool)>[
        (false, true),
        (true, false),
        (true, true),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        final container = await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          nowPlayingLayout: 'coverFirst',
          nowPlayingFullCover: true,
          flatSurfaces: flat,
          flatAreas: FlatAreas(nowPlaying: nowPlaying),
        );
        final off = flat && nowPlaying;
        final button = tester.widget<SegmentedButton<String>>(effect);
        expect(button.onSelectionChanged, off ? isNull : isNotNull);
        expect(button.selected, {'shadow'});
        expect(
          find.text(l10n.appearanceNowPlayingCardEffectFlatNote),
          off ? findsOneWidget : findsNothing,
        );
        final stored = await tester.runAsync(
          container.read(navisDatabaseProvider).appSettingsDao.getSettings,
        );
        expect(stored!.nowPlayingCardEffect, 'shadow');
      }
    });

    testWidgets('with Full Cover on, Card Effect offers Shadow and Glow', (
      tester,
    ) async {
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        nowPlayingLayout: 'coverFirst',
        nowPlayingFullCover: true,
      );
      final button = tester.widget<SegmentedButton<String>>(effect);
      expect(button.segments.map((s) => s.value), ['shadow', 'glow']);
      expect(button.selected, {'shadow'});
      await tester.tap(
        find.descendant(
          of: effect,
          matching: find.text(l10n.appearanceNowPlayingCardEffectGlow),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final stored = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(stored!.nowPlayingCardEffect, 'glow');
    });
  });

  group('Lyrics Style row', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final selector = find.byKey(
      const ValueKey<String>('lyricsModeStyleSelector'),
    );

    testWidgets('desktop shows two segments under Now Playing Layout', (
      tester,
    ) async {
      debugDesktopRuntimeOverride = true;
      setAdaptiveTestViewport(tester, const Size(1280, 1400));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 1400),
          safePadding: EdgeInsets.zero,
        ),
      );
      expect(find.text(l10n.appearanceLyricsModeStyleLabel), findsOneWidget);
      final button = tester.widget<SegmentedButton<String>>(selector);
      expect(button.segments.map((s) => s.value), ['coverStays', 'immersive']);
      expect(button.selected, {'coverStays'});
      expect(
        find.textContaining(l10n.appearanceLyricsModeStyleCoverStaysSub),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(selector).dy,
        greaterThan(
          tester
              .getBottomLeft(
                find.byKey(const ValueKey<String>('nowPlayingLayoutSelector')),
              )
              .dy,
        ),
      );
    });

    testWidgets('tapping Immersive writes it; the description follows', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1280, 1400));
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 1400),
          safePadding: EdgeInsets.zero,
        ),
      );
      await tester.tap(
        find.descendant(
          of: selector,
          matching: find.text(l10n.appearanceLyricsModeStyleImmersive),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final stored = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(stored!.lyricsModeStyle, 'immersive');

      await tester.pumpWidget(const SizedBox());
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        lyricsModeStyle: 'immersive',
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 1400),
          safePadding: EdgeInsets.zero,
        ),
      );
      expect(
        find.textContaining(l10n.appearanceLyricsModeStyleImmersiveSub),
        findsOneWidget,
      );
    });

    for (final (size, shows) in <(Size, bool)>[
      (const Size(1280, 800), true),
      (const Size(800, 1280), true),
      (const Size(1194, 834), false),
      (const Size(390, 844), false),
    ]) {
      testWidgets('touch ${size.width.toInt()}x${size.height.toInt()}: the '
          'row ${shows ? 'shows' : 'is absent'}', (tester) async {
        setAdaptiveTestViewport(tester, size);
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: false,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
        );
        expect(
          find.text(l10n.appearanceLyricsModeStyleLabel, skipOffstage: false),
          shows ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('touch shows no Lyrics Style row', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 1800));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(selector, findsNothing);
      expect(find.text(l10n.appearanceLyricsModeStyleLabel), findsNothing);
    });
  });

  group('Waveform group', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final modeSelector = find.byKey(
      const ValueKey<String>('waveformSeekBarSelector'),
    );
    final styleSelector = find.byKey(
      const ValueKey<String>('waveformStyleSelector'),
    );
    final handleSwitch = find.byKey(
      const ValueKey<String>('waveformShowHandleSwitch'),
    );

    Future<dynamic> stored(WidgetTester tester, ProviderContainer c) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      return tester.runAsync(
        c.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
    }

    Future<ProviderContainer> pump(
      WidgetTester tester, {
      String? mode,
      bool performanceActive = false,
    }) {
      setAdaptiveTestViewport(tester, const Size(390, 2800));
      return pumpAppearance(
        tester,
        page: AppearancePage.layout,
        waveformSeekBar: mode,
        performanceActive: performanceActive,
      );
    }

    testWidgets('defaults: On, Bars, handle off', (tester) async {
      await pump(tester);
      expect(tester.widget<SegmentedButton<String>>(modeSelector).selected, {
        'always',
      });
      expect(tester.widget<SegmentedButton<String>>(styleSelector).selected, {
        'bars',
      });
      bool on(Finder f) => tester
          .widget<Switch>(find.descendant(of: f, matching: find.byType(Switch)))
          .value;
      expect(on(handleSwitch), isFalse);
    });

    testWidgets('Off writes off without a dialog', (tester) async {
      final c = await pump(tester);
      await tester.tap(
        find.descendant(
          of: modeSelector,
          matching: find.text(l10n.appearanceWaveformModeOff),
        ),
      );
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await stored(tester, c))!.waveformSeekBar, 'off');
    });

    testWidgets('On writes always without a dialog', (tester) async {
      final c = await pump(tester, mode: 'off');
      await tester.tap(
        find.descendant(
          of: modeSelector,
          matching: find.text(l10n.appearanceWaveformModeOn),
        ),
      );
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await stored(tester, c))!.waveformSeekBar, 'always');
    });

    testWidgets('Off hides the style and handle rows', (tester) async {
      await pump(tester, mode: 'off');
      expect(modeSelector, findsOneWidget);
      expect(styleSelector, findsNothing);
      expect(handleSwitch, findsNothing);
    });

    testWidgets('iOS has the waveform rows', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await pump(tester);
        expect(modeSelector, findsOneWidget);
        expect(styleSelector, findsOneWidget);
        expect(handleSwitch, findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Mirrored writes the style', (tester) async {
      final c = await pump(tester);
      await tester.tap(
        find.descendant(
          of: styleSelector,
          matching: find.text(l10n.appearanceWaveformStyleMirrored),
        ),
      );
      await tester.pump();
      expect((await stored(tester, c))!.waveformStyle, 'mirrored');
    });

    testWidgets('the handle switch writes', (tester) async {
      final c = await pump(tester);
      await tester.tap(handleSwitch);
      await tester.pump();
      expect((await stored(tester, c))!.waveformShowHandle, isTrue);
    });

    testWidgets('Performance Mode says so and keeps the stored choice', (
      tester,
    ) async {
      final c = await pump(tester, mode: 'always', performanceActive: true);
      expect(
        find.text(l10n.appearanceDynamicAlbumColorPerformanceSub),
        findsOneWidget,
      );
      expect((await stored(tester, c))!.waveformSeekBar, isNot('off'));
      expect(tester.widget<SegmentedButton<String>>(modeSelector).selected, {
        'always',
      });
    });
  });

  group('Navigation group', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final selector = find.byKey(const ValueKey<String>('navBarStyleSelector'));
    final hideSwitch = find.byKey(
      const ValueKey<String>('navHideOnScrollSwitch'),
    );
    final separation = find.byKey(
      const ValueKey<String>('playerSeparationSelector'),
    );
    final navLabels = find.byKey(
      const ValueKey<String>('floatingNavLabelsSelector'),
    );

    Future<dynamic> stored(WidgetTester tester, ProviderContainer c) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      return tester.runAsync(
        c.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
    }

    testWidgets('phone: two segments, Floating selected, '
        'description under the label', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 2800));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(find.text(l10n.appearanceNavBarStyleLabel), findsOneWidget);
      final button = tester.widget<SegmentedButton<String>>(selector);
      expect(button.segments.map((s) => s.value), ['floating', 'docked']);
      expect(button.selected, {'floating'});
      expect(
        find.textContaining(l10n.appearanceNavBarStyleFloatingSub),
        findsOneWidget,
      );
      expect(hideSwitch, findsOneWidget);
      expect(
        tester
            .widget<Switch>(
              find.descendant(of: hideSwitch, matching: find.byType(Switch)),
            )
            .value,
        isFalse,
      );
    });

    testWidgets('the description follows the stored style', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 2800));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        navBarStyle: 'docked',
      );
      expect(
        find.textContaining(l10n.appearanceNavBarStyleDockedSub),
        findsOneWidget,
      );
    });

    testWidgets('tapping Docked writes docked', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 2400));
      final c = await pumpAppearance(tester, page: AppearancePage.layout);
      await tester.tap(
        find.descendant(of: selector, matching: find.text('Docked')),
      );
      await tester.pump();
      expect((await stored(tester, c))!.navBarStyle, 'docked');
    });

    testWidgets('the Hide on Scroll switch writes', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 2400));
      final c = await pumpAppearance(tester, page: AppearancePage.layout);
      await tester.tap(hideSwitch);
      await tester.pump();
      expect((await stored(tester, c))!.navHideOnScroll, isTrue);
    });

    for (final (name, size) in <(String, Size)>[
      ('tablet portrait', Size(800, 1280)),
      ('tablet landscape', Size(1194, 834)),
      ('desktop', Size(1280, 800)),
      ('compact wide', Size(844, 390)),
    ]) {
      testWidgets('$name: the rows are absent', (tester) async {
        setAdaptiveTestViewport(tester, size);
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: name == 'desktop',
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
        );
        expect(selector, findsNothing);
        expect(hideSwitch, findsNothing);
        expect(separation, findsNothing);
        expect(navLabels, findsNothing);
        expect(
          find.text(l10n.appearanceNavBarStyleLabel, skipOffstage: false),
          findsNothing,
        );
      });
    }

    testWidgets(
      'phone, Floating nav and mini player: Player Separation is Divider, '
      'Plate, None with None selected',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        await pumpAppearance(tester, page: AppearancePage.layout);
        expect(find.text(l10n.appearancePlayerSeparationLabel), findsOneWidget);
        final button = tester.widget<SegmentedButton<String>>(separation);
        expect(button.segments.map((s) => s.value), [
          'divider',
          'plate',
          'none',
        ]);
        expect(button.selected, {'none'});
      },
    );

    for (final (name, nav, mini) in <(String, String, String)>[
      ('Docked nav', 'docked', 'floating'),
    ]) {
      testWidgets('$name: Player Separation is absent', (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          navBarStyle: nav,
          miniPlayerStyle: mini,
        );
        expect(selector, findsOneWidget);
        expect(separation, findsNothing);
      });
    }

    testWidgets('Compact mini player + Floating nav: Player Separation shows', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 2800));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        navBarStyle: 'floating',
        miniPlayerStyle: 'compact',
      );
      expect(separation, findsOneWidget);
    });

    for (final nav in <String>['floating', 'docked']) {
      testWidgets('$nav: Nav Bar Labels is Icon Only, Labels, Classic with '
          'Labels selected', (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          navBarStyle: nav,
          miniPlayerStyle: 'compact',
        );
        expect(
          find.text(l10n.appearanceFloatingNavLabelsLabel),
          findsOneWidget,
        );
        final button = tester.widget<SegmentedButton<String>>(navLabels);
        expect(button.segments.map((s) => s.value), [
          'icons',
          'labels',
          'classic',
        ]);
        expect(button.selected, {'labels'});
      });
    }

    for (final (label, key) in <(String, String)>[
      ('Icon Only', 'icons'),
      ('Classic', 'classic'),
    ]) {
      testWidgets('tapping $label writes $key', (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        final c = await pumpAppearance(tester, page: AppearancePage.layout);
        await tester.tap(
          find.descendant(of: navLabels, matching: find.text(label)),
        );
        await tester.pump();
        expect((await stored(tester, c))!.floatingNavLabels, key);
      });
    }

    testWidgets('tapping Plate writes plate', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 2800));
      final c = await pumpAppearance(tester, page: AppearancePage.layout);
      await tester.tap(
        find.descendant(of: separation, matching: find.text('Plate')),
      );
      await tester.pump();
      expect((await stored(tester, c))!.playerSeparation, 'plate');
    });
  });

  group('Mini Player Style row', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final selector = find.byKey(
      const ValueKey<String>('miniPlayerStyleSelector'),
    );

    final compactSwitch = find.byKey(
      const ValueKey<String>('miniPlayerCompactSwitch'),
    );

    Future<String?> storedStyle(
      WidgetTester tester,
      ProviderContainer c,
    ) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      final row = await tester.runAsync(
        c.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      return row!.miniPlayerStyle;
    }

    testWidgets(
      'phone Layout shows three segments, Floating, Compact and Docked',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        await pumpAppearance(tester, page: AppearancePage.layout);
        expect(find.text(l10n.appearanceMiniPlayerStyleLabel), findsOneWidget);
        final button = tester.widget<SegmentedButton<String>>(selector);
        expect(button.segments.map((s) => s.value), [
          'floating',
          'compact',
          'docked',
        ]);
        expect(button.selected, {'floating'});
        expect(
          find.textContaining(l10n.appearanceMiniPlayerStyleFloatingSub),
          findsOneWidget,
        );
        expect(compactSwitch, findsNothing);
      },
    );

    for (final (nav, allowed) in <(String, bool)>[
      ('floating', false),
      ('docked', true),
    ]) {
      testWidgets('phone, $nav bar: stored Docked, enabled is $allowed', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          miniPlayerStyle: 'docked',
          navBarStyle: nav,
        );
        final button = tester.widget<SegmentedButton<String>>(selector);
        expect(
          button.segments.singleWhere((s) => s.value == 'docked').enabled,
          allowed,
        );
        expect(button.selected, {allowed ? 'docked' : 'floating'});
        expect(
          find.textContaining(l10n.appearanceMiniPlayerStyleDockedNeedsNavBar),
          allowed ? findsNothing : findsOneWidget,
        );
        // Player Separation follows the style that is drawn.
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is SettingsSearchTarget &&
                w.item == SettingsSearchItem.playerSeparation,
          ),
          allowed ? findsNothing : findsOneWidget,
        );
      });
    }

    // Legacy keys are mapped by the repository, so only these reach the UI.
    for (final (stored, selected) in <(String, String)>[
      ('docked', 'docked'),
      ('compact', 'compact'),
      ('floating', 'floating'),
    ]) {
      testWidgets('a stored $stored selects $selected', (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          miniPlayerStyle: stored,
          navBarStyle: 'docked',
        );
        expect(tester.widget<SegmentedButton<String>>(selector).selected, {
          selected,
        });
      });
    }

    for (final (from, tap, to) in <(String, String, String)>[
      ('floating', 'compact', 'compact'),
      ('compact', 'floating', 'floating'),
      ('floating', 'docked', 'docked'),
      ('docked', 'compact', 'compact'),
    ]) {
      testWidgets('$from: tapping $tap writes $to', (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 2800));
        final container = await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          miniPlayerStyle: from,
          navBarStyle: 'docked',
        );
        await tester.tap(
          find.descendant(
            of: selector,
            matching: find.text(switch (tap) {
              'compact' => l10n.appearanceMiniPlayerStyleCompact,
              'docked' => l10n.appearanceMiniPlayerStyleDocked,
              _ => l10n.appearanceMiniPlayerStyleFloating,
            }),
          ),
        );
        expect(await storedStyle(tester, container), to);
      });
    }

    final progress = find.byKey(
      const ValueKey<String>('miniPlayerProgressSelector'),
    );

    testWidgets('Progress row: five radios, Ring selected on a fresh DB', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 3600));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(find.text(l10n.appearanceMiniPlayerProgressLabel), findsOneWidget);
      expect(
        find.descendant(
          of: progress,
          matching: find.byType(RadioListTile<String>),
        ),
        findsNWidgets(5),
      );
      expect(tester.widget<RadioGroup<String>>(progress).groupValue, 'ring');
      for (final copy in [
        l10n.appearanceMiniPlayerProgressRing,
        l10n.appearanceMiniPlayerProgressEdgeLine,
        l10n.appearanceMiniPlayerProgressFill,
        l10n.appearanceMiniPlayerProgressCoverRing,
        l10n.appearanceMiniPlayerProgressOff,
      ]) {
        expect(
          find.descendant(of: progress, matching: find.text(copy)),
          findsOneWidget,
        );
      }
    });

    testWidgets('tapping Fill writes it', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 3600));
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('miniPlayerProgress-fill')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final stored = await tester.runAsync(
        container.read(navisDatabaseProvider).appSettingsDao.getSettings,
      );
      expect(stored!.miniPlayerProgress, 'fill');
    });

    testWidgets('desktop Layout has no Mini Player rows', (tester) async {
      debugDesktopRuntimeOverride = true;
      setAdaptiveTestViewport(tester, const Size(1280, 1400));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 1400),
          safePadding: EdgeInsets.zero,
        ),
      );
      expect(selector, findsNothing);
      expect(compactSwitch, findsNothing);
      expect(progress, findsNothing);
    });

    testWidgets('tablet Layout (800x2400) shows the style and progress rows', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(800, 2400));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(selector, findsOneWidget);
      expect(progress, findsOneWidget);
    });

    testWidgets('compact-wide landscape Layout has no row', (tester) async {
      setAdaptiveTestViewport(tester, const Size(844, 390));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(selector, findsNothing);
      expect(compactSwitch, findsNothing);
      expect(progress, findsNothing);
    });

    testWidgets('Shape page is named Cover Shape', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 1400));
      await pumpAppearance(tester, page: AppearancePage.shape);
      expect(find.text('Cover Shape'), findsOneWidget);
      expect(find.text(l10n.appearanceNpArtShapeSub), findsOneWidget);
      expect(find.textContaining('Mini Player Shape'), findsNothing);
    });

    testWidgets('desktop Shape sub points at Mini Player Shape', (
      tester,
    ) async {
      debugDesktopRuntimeOverride = true;
      addTearDown(() => debugDesktopRuntimeOverride = null);
      setAdaptiveTestViewport(tester, const Size(1280, 1400));
      await pumpAppearance(tester, page: AppearancePage.shape);
      expect(find.text(l10n.appearanceNpArtShapeDesktopSub), findsOneWidget);
      expect(find.textContaining('Floating Shape'), findsNothing);
    });
  });

  group('Layout page bands', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final miniStyle = find.byKey(
      const ValueKey<String>('miniPlayerStyleSelector'),
    );
    final coverFirst = find.byKey(
      const ValueKey<String>('nowPlayingLayout-coverFirst'),
    );

    List<String> sectionLabels(WidgetTester tester) => <String>[
      for (final section
          in tester
              .widget<SectionPreviewScrollView>(
                find.byType(SectionPreviewScrollView),
              )
              .sections)
        section.label,
    ];

    testWidgets('a phone has five sections in order', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(sectionLabels(tester), <String>[
        l10n.appearanceSectionNowPlaying,
        l10n.appearanceNavigationCaption,
        l10n.appearanceMiniPlayerCaption,
        l10n.appearanceDensityLabel,
        l10n.appearanceSectionArtwork,
      ]);
      expect(sectionLabels(tester), <String>[
        'Now Playing',
        'Navigation',
        'Mini Player',
        'Density',
        'Artwork',
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop has four sections and the Lyrics Style row', (
      tester,
    ) async {
      debugDesktopRuntimeOverride = true;
      setAdaptiveTestViewport(tester, const Size(1280, 1400));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 1400),
          safePadding: EdgeInsets.zero,
        ),
      );
      expect(sectionLabels(tester), <String>[
        l10n.appearanceSectionNowPlaying,
        l10n.appearanceMiniPlayerCaption,
        l10n.appearanceDensityLabel,
        l10n.appearanceSectionArtwork,
      ]);
      expect(miniStyle, findsNothing);
      expect(
        find.byKey(const ValueKey<String>('lyricsModeStyleSelector')),
        findsOneWidget,
      );
    });

    testWidgets('a short window is a plain list', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 520));
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(find.byType(SectionPreviewScrollView), findsOneWidget);
      expect(find.text(l10n.appearancePreviewCounter(1, 4)), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('nowPlayingLayout-classic')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cover First shows its hint and never writes the Background', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1800));
      final container = await pumpAppearance(
        tester,
        page: AppearancePage.layout,
      );
      expect(
        find.descendant(
          of: coverFirst,
          matching: find.text(l10n.appearanceNowPlayingLayoutModernHint),
        ),
        findsOneWidget,
      );
      // The hint is the tile's second line, not repeated in the first.
      expect(
        find.text(l10n.appearanceNowPlayingLayoutModernSub),
        findsOneWidget,
      );
      final dao = container.read(navisDatabaseProvider).appSettingsDao;
      final before = await tester.runAsync(dao.getSettings);
      await tester.ensureVisible(coverFirst);
      await tester.tap(coverFirst);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final after = await tester.runAsync(dao.getSettings);
      expect(after!.nowPlayingLayout, 'coverFirst');
      expect(after.nowPlayingBackground, before!.nowPlayingBackground);
    });

    for (final width in <double>[360, 320]) {
      testWidgets('Mini Player Style is one line at $width dp', (tester) async {
        setAdaptiveTestViewport(tester, Size(width, 2200));
        await tester.runAsync(
          (FontLoader(
            'TestInter',
          )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
        );
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          theme: ThemeData(fontFamily: 'TestInter'),
        );
        final texts = find.descendant(
          of: miniStyle,
          matching: find.byType(Text),
        );
        expect(texts, findsNWidgets(3));
        for (final text in texts.evaluate()) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.byWidget(text.widget),
          );
          final label = paragraph.text.toPlainText();
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
          final oneLine = TextPainter(
            text: paragraph.text,
            textDirection: TextDirection.ltr,
            textScaler: paragraph.textScaler,
          )..layout();
          expect(
            paragraph.size.height,
            moreOrLessEquals(oneLine.height, epsilon: 0.5),
            reason: '$label wrapped',
          );
          expect(paragraph.size.width, greaterThanOrEqualTo(oneLine.width));
        }
        expect(tester.takeException(), isNull);
      });
    }

    // Search results open the page at one row: it is built, scrolled below
    // the band and lit.
    for (final item in <SettingsSearchItem>[
      SettingsSearchItem.nowPlayingLayout,
      SettingsSearchItem.miniPlayerProgress,
      SettingsSearchItem.artistView,
    ]) {
      testWidgets('search focus on ${item.name} shows and lights its row', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await pumpAppearance(tester, page: AppearancePage.layout, focus: item);
        final target = find.byWidgetPredicate(
          (w) => w is SettingsSearchTarget && w.item == item,
        );
        expect(target, findsOneWidget);
        final rect = tester.getRect(target);
        expect(
          rect.top,
          greaterThanOrEqualTo(kSectionPreviewBandHeight + kSectionDashZone),
          reason: 'below the pinned band',
        );
        expect(rect.top, lessThan(844));
        final lit = tester.widget<AnimatedContainer>(
          find
              .descendant(of: target, matching: find.byType(AnimatedContainer))
              .first,
        );
        final border =
            (lit.foregroundDecoration! as BoxDecoration).border!
                as BorderDirectional;
        expect(border.start.color, isNot(Colors.transparent));
        await tester.pump(const Duration(seconds: 3));
      });
    }

    testWidgets('section headings are headers, stages are excluded', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final handle = tester.ensureSemantics();
      await pumpAppearance(tester, page: AppearancePage.layout);
      expect(
        find.ancestor(
          of: find.byType(NowPlayingLayoutPreviewStage),
          matching: find.byWidgetPredicate(
            (w) => w is ExcludeSemantics && w.excluding,
          ),
        ),
        findsWidgets,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceHeading(
              title: 'Section',
              level: AppearanceHeadingLevel.section,
            ),
          ),
        ),
      );
      final heading = find.byType(AppearanceHeading);
      expect(tester.getSemantics(heading).flagsCollection.isHeader, isTrue);
      handle.dispose();
    });

    testWidgets('the layout radio list stays one group in order', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1800));
      await pumpAppearance(tester, page: AppearancePage.layout);
      final tops = <double>[
        for (final key in <String>['classic', 'coverFirst'])
          tester
              .getTopLeft(find.byKey(ValueKey<String>('nowPlayingLayout-$key')))
              .dy,
      ];
      expect(tops, orderedEquals(<double>[...tops]..sort()));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('nowPlayingLayoutSelector')),
          matching: find.byType(RadioListTile<String>),
        ),
        findsNWidgets(2),
        reason: 'one group holds the two phone layouts',
      );
    });

    // Two-pane Settings with the preview as a column (body >= 1100): a result
    // into a Layout row must still end up on screen.
    for (final (name, desktop) in <(String, bool)>[
      ('tablet', false),
      ('desktop', true),
    ]) {
      for (final item in <SettingsSearchItem>[
        SettingsSearchItem.miniPlayerProgress,
        SettingsSearchItem.artistView,
        SettingsSearchItem.nowPlayingLayout,
      ]) {
        if (desktop && item == SettingsSearchItem.miniPlayerProgress) {
          continue; // desktop has no mini player rows
        }
        testWidgets('1280x800 $name column: search focus on ${item.name} '
            'is on screen and lit', (tester) async {
          setAdaptiveTestViewport(tester, const Size(1280, 800));
          await pumpAppearance(
            tester,
            page: AppearancePage.layout,
            focus: item,
            previewColumn: 300,
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktop,
              viewportSize: const Size(1280, 800),
              safePadding: EdgeInsets.zero,
            ),
          );
          await tester.pump(const Duration(milliseconds: 600));
          expect(find.byType(SliverPersistentHeader), findsNothing);
          expect(
            find.byKey(const ValueKey<String>('sectionPreviewFrame')),
            findsOneWidget,
          );
          final target = find.byWidgetPredicate(
            (w) => w is SettingsSearchTarget && w.item == item,
          );
          expect(target, findsOneWidget);
          final rect = tester.getRect(target);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.top, lessThan(800));
          final lit = tester.widget<AnimatedContainer>(
            find
                .descendant(
                  of: target,
                  matching: find.byType(AnimatedContainer),
                )
                .first,
          );
          final border =
              (lit.foregroundDecoration! as BoxDecoration).border!
                  as BorderDirectional;
          expect(border.start.color, isNot(Colors.transparent));
          await tester.pump(const Duration(seconds: 3));
        });
      }
    }

    // Test 7: nothing overflows, at the top or scrolled to the last section.
    final configs = <(Size, bool, double?)>[
      // (size, desktop runtime, preview column width)
      (const Size(320, 640), false, null),
      (const Size(390, 844), false, null),
      (const Size(800, 1280), false, null),
      (const Size(1280, 800), false, 300),
      (const Size(1280, 800), true, 300),
      (const Size(1920, 1080), true, 360),
    ];
    for (final (size, desktop, column) in configs) {
      for (final scale in <double>[1, 2]) {
        for (final dark in <bool>[false, true]) {
          testWidgets(
            'no overflow at ${size.width.toInt()}x${size.height.toInt()}'
            '${desktop ? ' desktop' : ''} text x$scale '
            '${dark ? 'dark' : 'light'}',
            (tester) async {
              setAdaptiveTestViewport(tester, size);
              await pumpAppearance(
                tester,
                page: AppearancePage.layout,
                textScaler: TextScaler.linear(scale),
                theme: dark
                    ? buildDarkTheme(defaultColorSchemeSeedColor)
                    : null,
                previewColumn: column,
                adaptiveContext: size.width >= 800
                    ? resolveAdaptiveContext(
                        desktopRuntime: desktop,
                        viewportSize: size,
                        safePadding: EdgeInsets.zero,
                      )
                    : null,
              );
              expect(tester.takeException(), isNull);
              for (final state in tester.stateList<ScrollableState>(
                find.byType(Scrollable),
              )) {
                final scrollable = state.position;
                scrollable.jumpTo(scrollable.maxScrollExtent);
                await tester.pump();
                await tester.pump();
              }
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }

    testWidgets('golden: phone band, light', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await pumpAppearance(tester, page: AppearancePage.layout);
      await expectLater(
        find.byType(AppearanceSettingsScreen),
        matchesGoldenFile('goldens/appearance_layout_phone_band.png'),
      );
    });

    testWidgets('golden: desktop preview column, dark', (tester) async {
      debugDesktopRuntimeOverride = true;
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        theme: buildDarkTheme(defaultColorSchemeSeedColor),
        previewColumn: 300,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 800),
          safePadding: EdgeInsets.zero,
        ),
      );
      await expectLater(
        find.byType(AppearanceSettingsScreen),
        matchesGoldenFile('goldens/appearance_layout_desktop_column.png'),
      );
    });
  });

  group('Colors page bands', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final title = find.byKey(const ValueKey<String>('miniScreenTitle'));
    final sectionLabels = <String>[
      l10n.appearanceLooksLabel,
      l10n.appearanceThemeModeLabel,
      l10n.appearanceColorStyleLabel,
      l10n.appearanceColorSchemeLabel,
      l10n.appearanceDynamicAlbumColorLabel,
      l10n.appearanceColorTuningLabel,
      l10n.appearanceNightScheduleLabel,
      l10n.appearanceAlbumArtShadeLabel,
    ];

    List<PreviewSection> sections(WidgetTester tester) => tester
        .widget<SectionPreviewScrollView>(find.byType(SectionPreviewScrollView))
        .sections;

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    Finder dash(int i) => find.byKey(ValueKey<String>('sectionIndicator$i'));

    // Eight sections use the scrollable tab strip: slide it until the tab shows.
    Future<void> tapDash(WidgetTester tester, int i) async {
      final view = tester.view.physicalSize / tester.view.devicePixelRatio;
      while (tester.getRect(dash(i)).right > view.width) {
        await tester.drag(find.byType(TabBar), const Offset(-120, 0));
        await tester.pump();
      }
      await tester.tap(dash(i));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('eight sections: seven Mini screens, then Album Art Shade', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await pumpAppearance(tester);
      expect(sections(tester).map((s) => s.label), sectionLabels);
      expect(sections(tester).map((s) => s.stage.runtimeType), <Type>[
        for (var i = 0; i < 7; i++) MiniScreenPreviewStage,
        AlbumArtShadePreviewStage,
      ]);
      // Eight sections are more than dashes can hold: the tab strip shows.
      expect(find.byType(TabBar), findsOneWidget);
      expect(find.text('1 / 8'), findsNothing);
      expect(find.byType(MiniScreenPreviewStage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Accent only changes the label; Album Art Shade swaps the stage',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await pumpAppearance(tester);
        final stage = tester.element(find.byType(MiniScreenPreviewStage));
        await tapDash(tester, 3);
        expect(
          find.text(
            l10n.appearancePreviewLabel(l10n.appearanceColorSchemeLabel),
          ),
          findsOneWidget,
        );
        expect(
          tester.element(find.byType(MiniScreenPreviewStage)),
          same(stage),
          reason: 'same surface, no push',
        );
        expect(find.byType(AlbumArtShadePreviewStage), findsNothing);
        position(tester).jumpTo(position(tester).maxScrollExtent);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(MiniScreenPreviewStage), findsNothing);
        expect(find.byType(AlbumArtShadePreviewStage), findsOneWidget);
        expect(
          find.text(
            l10n.appearancePreviewLabel(l10n.appearanceAlbumArtShadeLabel),
          ),
          findsOneWidget,
        );
      },
    );

    for (final size in <Size>[const Size(390, 844), const Size(320, 640)]) {
      testWidgets(
        'the Mini screen title is legible at ${size.width.toInt()} dp',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          await pumpAppearance(tester);
          final rect = tester.getRect(title);
          // The line box is ~15.3 at the stage's ~0.95 scale; 13 fails below ~0.8.
          expect(rect.height, greaterThanOrEqualTo(13));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('text scale 2: no overflow and the stage text stays put', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await pumpAppearance(tester);
      final base = tester.getRect(title);
      await pumpAppearance(tester, textScaler: const TextScaler.linear(2));
      expect(tester.takeException(), isNull);
      // Clamped to 1: the text only shrinks with the stage (the band's label
      // takes more room at 2x), it never grows.
      final big = tester.getRect(title).height;
      expect(big, lessThanOrEqualTo(base.height));
      expect(big, greaterThan(base.height * 0.8));
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlbumArtShadePreviewStage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a wide window shows the stage in the column, no band', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpAppearance(
        tester,
        previewColumn: 300,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: const Size(1280, 800),
          safePadding: EdgeInsets.zero,
        ),
      );
      expect(find.byType(SliverPersistentHeader), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('sectionPreviewFrame')),
          matching: find.byType(MiniScreenPreviewStage),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('semantics: the label, never the decorative stage', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final handle = tester.ensureSemantics();
      await pumpAppearance(tester);
      expect(
        find.bySemanticsLabel('Preview · ${l10n.appearanceLooksLabel}'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Low Tide'), findsNothing);
      expect(find.bySemanticsLabel('M. Vey'), findsNothing);
      handle.dispose();
    });

    for (final item in <SettingsSearchItem>[
      SettingsSearchItem.themeMode,
      SettingsSearchItem.colorScheme,
    ]) {
      testWidgets('search focus on ${item.name} lands below the band, lit', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await pumpAppearance(tester, focus: item);
        await tester.pump(const Duration(milliseconds: 600));
        final target = find.byWidgetPredicate(
          (w) => w is SettingsSearchTarget && w.item == item,
        );
        expect(target, findsOneWidget);
        final rect = tester.getRect(target);
        // The page bar (56) and the band (188) sit above the list.
        expect(rect.top, greaterThanOrEqualTo(56 + 188));
        expect(rect.top, lessThan(844));
        final lit = tester.widget<AnimatedContainer>(
          find
              .descendant(of: target, matching: find.byType(AnimatedContainer))
              .first,
        );
        final border =
            (lit.foregroundDecoration! as BoxDecoration).border!
                as BorderDirectional;
        expect(border.start.color, isNot(Colors.transparent));
        await tester.pump(const Duration(seconds: 3));
      });
    }

    testWidgets('a short window is a plain list with every control', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 520));
      await pumpAppearance(tester);
      expect(find.byType(SliverPersistentHeader), findsNothing);
      expect(find.text('1 / 8'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('FP1 phone fidelity: headings, segments, accent grid', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    // Real glyph widths: Ahem would push every label into the fallbacks.
    setUpAll(() async {
      await (FontLoader(
        navisFontFamily,
      )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load();
    });

    void phone(WidgetTester tester, {double width = 390, double h = 4000}) {
      tester.view.physicalSize = Size(width, h);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    double top(WidgetTester tester, String text) =>
        tester.getTopLeft(pageText(text).first).dy;

    Finder iconsIn(Finder segmented) =>
        find.descendant(of: segmented, matching: find.byType(Icon));

    Finder segmentedWith(String label) => find
        .ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is SegmentedButton),
        )
        .first;

    testWidgets('Colors has no Theme/Color group headings and no Divider', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, themeMode: 'system', settle: false);
      for (final title in <String>[
        l10n.appearanceSectionTheme,
        l10n.appearanceSectionColor,
      ]) {
        expect(
          find.byWidgetPredicate(
            (w) => w is AppearanceHeading && w.title == title,
          ),
          findsNothing,
          reason: title,
        );
      }
      expect(find.byType(Divider), findsNothing);
    });

    testWidgets('Layout has no Now Playing group heading', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.layout, settle: false);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is AppearanceHeading &&
              w.title == l10n.appearanceSectionNowPlaying,
        ),
        findsNothing,
      );
    });

    for (final level in AppearanceHeadingLevel.values) {
      testWidgets('${level.name} heading is titleLarge w600 onSurface', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: testTheme(buildLightTheme(defaultColorSchemeSeedColor)),
            home: Scaffold(
              body: AppearanceHeading(title: 'Heading', level: level),
            ),
          ),
        );
        final context = tester.element(find.text('Heading'));
        final theme = Theme.of(context);
        final style = tester.widget<Text>(find.text('Heading')).style!;
        expect(style.fontSize, theme.textTheme.titleLarge!.fontSize);
        expect(style.fontWeight, FontWeight.w600);
        expect(style.color, theme.colorScheme.onSurface);
      });
    }

    testWidgets('option headings keep the setup override', (tester) async {
      const override = TextStyle(fontSize: 31);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppearanceLayout(
              optionTitleStyle: override,
              child: const AppearanceHeading(title: 'Heading'),
            ),
          ),
        ),
      );
      expect(tester.widget<Text>(find.text('Heading')).style, override);
    });

    testWidgets('Looks-to-Theme Mode gap is at least 32 at 390', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, themeMode: 'system', settle: false);
      final looksBottom = tester
          .getBottomLeft(find.byType(AppearanceLooksOption))
          .dy;
      expect(
        top(tester, l10n.appearanceThemeModeLabel) - looksBottom,
        greaterThanOrEqualTo(32),
      );
    });

    testWidgets('descriptions are bodyMedium onSurfaceVariant', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.layout, settle: false);
      final theme = Theme.of(
        tester.element(find.byType(AppearanceChoiceSection).first),
      );
      final style = tester
          .widget<Text>(pageText(l10n.appearanceDensitySub))
          .style!;
      expect(style.fontSize, theme.textTheme.bodyMedium!.fontSize);
      expect(style.color, theme.colorScheme.onSurfaceVariant);
    });

    testWidgets('no icon in the Theme Mode segments at 390 or 600', (
      tester,
    ) async {
      for (final width in <double>[390, 600]) {
        phone(tester, width: width);
        await pumpAppearance(tester, themeMode: 'system', settle: false);
        expect(
          iconsIn(find.byType(SegmentedButton<String>).first),
          findsNothing,
          reason: '$width',
        );
        expect(find.text(l10n.appearanceThemeLight), findsOneWidget);
      }
    });

    testWidgets('no icon in the Auto source segments', (tester) async {
      phone(tester);
      await pumpAppearance(tester, themeMode: 'system', settle: false);
      expect(
        iconsIn(find.byKey(const ValueKey<String>('autoThemeSourceChoice'))),
        findsNothing,
      );
    });

    testWidgets('no icon in Density, Mini Player, Artist View and shapes', (
      tester,
    ) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.layout, settle: false);
      expect(
        iconsIn(find.byKey(const ValueKey<String>('densitySelector'))),
        findsNothing,
      );
      expect(
        iconsIn(find.byKey(const ValueKey<String>('miniPlayerStyleSelector'))),
        findsNothing,
      );
      expect(
        iconsIn(segmentedWith(l10n.appearanceArtistViewModeGrid)),
        findsNothing,
      );
      expect(iconsIn(segmentedWith(l10n.shapeCircle)), findsNothing);
      expect(find.text(l10n.shapeSquare), findsWidgets);
    });

    testWidgets('Corner Style still shows its glyphs', (tester) async {
      phone(tester);
      await pumpAppearance(tester, page: AppearancePage.shape, settle: false);
      final selector = find.byKey(
        const ValueKey<String>('cornerStyleSelector'),
      );
      expect(
        find.descendant(
          of: selector,
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 30 && w.height == 18,
          ),
        ),
        findsNWidgets(3),
      );
    });

    for (final width in <double>[390, 360]) {
      testWidgets('Artwork Size is one segmented row at $width', (
        tester,
      ) async {
        phone(tester, width: width);
        await pumpAppearance(
          tester,
          page: AppearancePage.layout,
          settle: false,
        );
        expect(find.byType(ChoiceChip), findsNothing);
        final selector = find.byKey(
          const ValueKey<String>('artworkSizeSelector'),
        );
        expect(selector, findsOneWidget);
        for (final label in <String>[
          l10n.appearanceGridDensityAuto,
          l10n.appearanceArtworkSizeSmall,
          l10n.appearanceArtworkSizeMedium,
          l10n.appearanceArtworkSizeLarge,
        ]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: selector, matching: find.text(label)),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
        }
      });
    }

    testWidgets('Artwork Size falls back to chips at 320 with 2x text', (
      tester,
    ) async {
      phone(tester, width: 320);
      await pumpAppearance(
        tester,
        page: AppearancePage.layout,
        textScaler: const TextScaler.linear(2),
        settle: false,
      );
      await tester.scrollUntilVisible(
        find.widgetWithText(ChoiceChip, l10n.appearanceArtworkSizeSmall),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(ChoiceChip), findsNWidgets(4));
      expect(
        find.byKey(const ValueKey<String>('artworkSizeSelector')),
        findsNothing,
      );
    });

    group('accent grid', () {
      const coral = 0xFFFFA08C;

      testWidgets('board seed coral selects the custom chip and names it', (
        tester,
      ) async {
        phone(tester);
        await pumpAppearance(tester, colorSeed: coral, settle: false);
        final rainbow = find.byKey(const ValueKey<String>('colorChip-rainbow'));
        expect(
          find.descendant(
            of: rainbow,
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text('Selected: Custom, #FFA08C'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ColorSchemeGrid),
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsOneWidget,
          reason: 'only the custom chip is checked',
        );
      });

      testWidgets('caption names Default and a preset', (tester) async {
        phone(tester);
        await pumpAppearance(tester, settle: false);
        expect(find.text('Selected: Default'), findsOneWidget);
        final red = presetColors.firstWhere((p) => p.color == Colors.red);
        await pumpAppearance(
          tester,
          colorSeed: red.color.toARGB32(),
          settle: false,
        );
        expect(find.text('Selected: ${red.name}'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('colorChip-rainbow')),
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsNothing,
        );
      });

      testWidgets('Neutral draws no seed dots, Night does', (tester) async {
        phone(tester);
        await pumpAppearance(tester, colorStyle: 'neutral', settle: false);
        bool isDot(Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('seedDot-');
        expect(find.byWidgetPredicate(isDot), findsNothing);
        await pumpAppearance(tester, colorStyle: 'night', settle: false);
        expect(find.byWidgetPredicate(isDot), findsWidgets);
      });

      testWidgets('seven chips per row at 390', (tester) async {
        phone(tester);
        await pumpAppearance(tester, settle: false);
        double dy(String key) => tester
            .getTopLeft(find.byKey(ValueKey<String>('colorChip-$key')))
            .dy;
        final keys = <String>[
          'default',
          for (final p in presetColors.take(7)) 'preset-${p.color.toARGB32()}',
        ];
        for (final key in keys.take(7)) {
          expect(dy(key), dy('default'), reason: key);
        }
        expect(dy(keys[7]), greaterThan(dy('default')), reason: 'wraps at 8');
        expect(
          tester.getSize(
            find.byKey(const ValueKey<String>('colorChip-default')),
          ),
          const Size(44, 44),
        );
      });
    });
  });
}
