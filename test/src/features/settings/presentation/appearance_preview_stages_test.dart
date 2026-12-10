import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/album_title_shade.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _Shape extends Notifier<String> {
  @override
  String build() => 'rounded';

  void set(String shape) => state = shape;
}

final _shape = NotifierProvider<_Shape, String>(_Shape.new);

void main() {
  late NavisDatabase database;
  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> pumpStage(
    WidgetTester tester,
    Widget stage, {
    bool flat = false,
    FlatAreas flatAreas = const FlatAreas(),
    bool reduced = false,
    List<Override> overrides = const <Override>[],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...withTestDatabase(database),
          coverArtShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          artistCardShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          nowPlayingArtShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          ...overrides,
        ],
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: testTheme(
            buildLightTheme(
              defaultColorSchemeSeedColor,
              flat: flat,
              flatAreas: flatAreas,
            ),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(width: 358, height: 130, child: stage),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('every stage builds in a frame-sized box without overflow', (
    tester,
  ) async {
    for (final stage in <Widget>[
      const ShapesPreviewStage(),
      const ArtGridPreviewStage(),
      const NowPlayingArtPreviewStage(),
      const FlatPreviewStage(),
      const MiniPlayerPreviewStage(),
      const DensityRowsPreviewStage(),
      const GridPreviewStage(),
      const NowPlayingLayoutPreviewStage(),
      const MiniScreenPreviewStage(),
      const AlbumArtShadePreviewStage(),
    ]) {
      await pumpStage(tester, stage);
      expect(tester.takeException(), isNull, reason: '${stage.runtimeType}');
    }
  });

  // Measured with the bundled Inter: flutter_test's Ahem is far too wide.
  testWidgets('Grid captions show whole and every tile gap is the same', (
    tester,
  ) async {
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    await inter.load();
    await pumpStage(tester, const ArtGridPreviewStage());
    // A title that does not fit scrolls (clipped mid-word), a subtitle ends
    // in an ellipsis.
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_MarqueeScroller',
      ),
      findsNothing,
    );
    for (final paragraph in tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byType(AlbumCardContent),
        matching: find.byType(RichText),
      ),
    )) {
      expect(paragraph.didExceedMaxLines, isFalse, reason: '${paragraph.text}');
    }
    Rect rect(Finder f, int i) => tester.getRect(f.at(i));
    final cards = find.byType(AlbumCardContent);
    final avatars = find.descendant(
      of: find.byType(ArtistCard),
      matching: find.byType(CoverArtImage),
    );
    expect(cards, findsNWidgets(2));
    expect(avatars, findsNWidgets(2));
    final cardGap = rect(cards, 1).left - rect(cards, 0).right;
    final avatarGap = rect(avatars, 1).left - rect(avatars, 0).right;
    expect(avatarGap, closeTo(cardGap, 0.01));
    expect(rect(avatars, 0).width, closeTo(rect(cards, 0).width, 0.01));
  });

  testWidgets('Shapes shows a real enabled button, a sheet and a card', (
    tester,
  ) async {
    await pumpStage(tester, const ShapesPreviewStage());
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNotNull);
    expect(find.text('Sheet Corner'), findsOneWidget);
    expect(find.text('Low Tide'), findsOneWidget);
  });

  group('art shape changes', () {
    for (final reduced in [false, true]) {
      testWidgets('land ${reduced ? 'at once when reduced' : 'after tint'}', (
        tester,
      ) async {
        await pumpStage(
          tester,
          const NowPlayingArtPreviewStage(),
          reduced: reduced,
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(NowPlayingArtPreviewStage)),
        );
        container.read(_shape.notifier).set('circle');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final shapes = find.byWidgetPredicate(
          (w) => w is KeyedSubtree && w.key is ValueKey<String>,
        );
        // Two switchers: the Now Playing cover and the mini player card.
        expect(shapes, reduced ? findsNWidgets(2) : findsNWidgets(4));
        await tester.pump(const Duration(milliseconds: 150));
        expect(shapes, findsNWidgets(2));
      });
    }
  });

  testWidgets('the mini player card radius follows the cover shape', (
    tester,
  ) async {
    await pumpStage(tester, const NowPlayingArtPreviewStage(), reduced: true);
    double radius() {
      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(MiniDockCard),
              matching: find.byType(Material),
            )
            .first,
      );
      final shape = material.shape! as RoundedRectangleBorder;
      return (shape.borderRadius as BorderRadius).topLeft.x;
    }

    expect(radius(), 16);
    ProviderScope.containerOf(
      tester.element(find.byType(NowPlayingArtPreviewStage)),
    ).read(_shape.notifier).set('circle');
    await tester.pump();
    await tester.pump();
    expect(radius(), 32);
    expect(find.text('Mini Player'), findsOneWidget);
  });

  group('Flat areas change their own tile', () {
    const none = FlatAreas(
      surfaces: false,
      nowPlaying: false,
      artworkText: false,
    );

    testWidgets('Panels and Shadows drops the panel shadow', (tester) async {
      Color? shadow() => tester
          .widget<Material>(
            find
                .descendant(
                  of: find.byType(Card),
                  matching: find.byType(Material),
                )
                .first,
          )
          .shadowColor;
      await pumpStage(tester, const FlatPreviewStage());
      final raised = shadow();
      await pumpStage(
        tester,
        const FlatPreviewStage(),
        flat: true,
        flatAreas: none.copyWith(surfaces: true),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(raised, isNot(Colors.transparent));
      expect(shadow(), Colors.transparent);
    });

    testWidgets('Now Playing swaps the gradient for a solid wash', (
      tester,
    ) async {
      BoxDecoration? backdrop() =>
          tester
                  .widget<AnimatedContainer>(
                    find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
                  )
                  .decoration!
              as BoxDecoration;
      await pumpStage(tester, const FlatPreviewStage());
      expect(backdrop()!.gradient, isNotNull);
      await pumpStage(
        tester,
        const FlatPreviewStage(),
        flat: true,
        flatAreas: none.copyWith(nowPlaying: true),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(backdrop()!.gradient, isNull);
    });

    testWidgets('Text Over Artwork moves the caption below the cover', (
      tester,
    ) async {
      double height() => tester.getSize(find.byType(AlbumCardContent)).height;
      await pumpStage(tester, const FlatPreviewStage());
      final over = height();
      await pumpStage(
        tester,
        const FlatPreviewStage(),
        flat: true,
        flatAreas: none.copyWith(artworkText: true),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(height(), greaterThan(over));
    });
  });

  group('Mini player stage', () {
    Future<void> pumpMini(
      WidgetTester tester, {
      String style = 'floating',
      String progress = 'ring',
      bool reduced = true,
    }) => pumpStage(
      tester,
      const MiniPlayerPreviewStage(),
      reduced: reduced,
      overrides: <Override>[
        appSettingsProvider.overrideWithValue(
          AsyncData(
            const AppSettingsModel.defaults().copyWith(
              miniPlayerStyle: style,
              miniPlayerProgress: progress,
            ),
          ),
        ),
      ],
    );

    Finder painter<T extends CustomPainter>() =>
        find.byWidgetPredicate((w) => w is CustomPaint && w.painter is T);

    testWidgets('each progress style draws its own mark', (tester) async {
      await pumpMini(tester, progress: 'ring');
      expect(painter<MiniProgressRingPainter>(), findsOneWidget);
      expect(painter<MiniProgressFillPainter>(), findsNothing);
      await pumpMini(tester, progress: 'coverRing');
      expect(painter<MiniProgressRingPainter>(), findsOneWidget);
      await pumpMini(tester, progress: 'fill');
      expect(painter<MiniProgressFillPainter>(), findsOneWidget);
      expect(painter<MiniProgressRingPainter>(), findsNothing);
      await pumpMini(tester, progress: 'edgeLine');
      expect(find.byType(FractionallySizedBox), findsOneWidget);
      expect(painter<MiniProgressRingPainter>(), findsNothing);
      await pumpMini(tester, progress: 'off');
      expect(find.byType(FractionallySizedBox), findsNothing);
      expect(painter<MiniProgressRingPainter>(), findsNothing);
      expect(painter<MiniProgressFillPainter>(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the ring sits on the play button, the cover ring on the '
        'cover', (tester) async {
      await pumpMini(tester, progress: 'ring');
      final play = tester.getCenter(find.byIcon(Icons.play_arrow));
      expect(tester.getCenter(painter<MiniProgressRingPainter>()), play);
      await pumpMini(tester, progress: 'coverRing');
      final cover = tester.getCenter(find.byType(CoverArtImage));
      expect(tester.getCenter(painter<MiniProgressRingPainter>()), cover);
    });

    testWidgets('floating, docked and compact differ in shape', (tester) async {
      double ratio() {
        final card = tester.getSize(find.byType(MiniDockCard));
        return card.height / card.width;
      }

      await pumpMini(tester, progress: 'off');
      expect(ratio(), closeTo(64 / 200, 0.001));
      await pumpMini(tester, style: 'compact', progress: 'off');
      expect(ratio(), closeTo(56 / 200, 0.001));
      await pumpMini(tester, style: 'docked', progress: 'off');
      expect(find.byType(MiniDockCard), findsNothing);
      expect(find.text('Docked'), findsOneWidget);
    });

    testWidgets('a change fades unless Reduce Motion is on', (tester) async {
      Duration fade() => tester
          .widget<AnimatedSwitcher>(
            find.descendant(
              of: find.byType(MiniPlayerPreviewStage),
              matching: find.byType(AnimatedSwitcher),
            ),
          )
          .duration;
      await pumpMini(tester, reduced: true);
      expect(fade(), Duration.zero);
      await pumpMini(tester, reduced: false);
      expect(fade(), isNot(Duration.zero));
    });
  });

  group('Now Playing layout stage', () {
    Future<void> pumpLayout(
      WidgetTester tester, {
      String layout = 'classic',
      String background = 'tinted',
      bool reduced = true,
    }) => pumpStage(
      tester,
      const NowPlayingLayoutPreviewStage(),
      reduced: reduced,
      overrides: <Override>[
        appSettingsProvider.overrideWithValue(
          AsyncData(
            const AppSettingsModel.defaults().copyWith(
              nowPlayingLayout: layout,
              nowPlayingBackground: NowPlayingBackground.parse(background),
            ),
          ),
        ),
      ],
    );

    Finder schematic(String layout) =>
        find.byKey(ValueKey<String>('nowPlayingLayoutSchematic-$layout'));

    testWidgets('the caption and drawing follow the selected layout', (
      tester,
    ) async {
      const names = <String, String>{
        'classic': 'Classic',
        'coverFirst': 'Cover First',
        'upNext': "Cover with What's Next",
        'justTheMusic': 'Just the Music',
      };
      for (final MapEntry(:key, :value) in names.entries) {
        await pumpLayout(tester, layout: key);
        expect(find.text(value), findsOneWidget, reason: key);
        expect(schematic(key), findsOneWidget, reason: key);
        expect(tester.takeException(), isNull, reason: key);
      }
    });

    testWidgets('layouts differ: Cover First fills the width, Just the Music '
        'has no seek bar, What\'s Next adds rows', (tester) async {
      Size cover() => tester.getSize(find.byType(CoverArtImage).first);
      Size phone(String layout) => tester.getSize(schematic(layout));
      await pumpLayout(tester, layout: 'classic');
      final classicCover = cover().width;
      await pumpLayout(tester, layout: 'coverFirst');
      expect(cover().width, phone('coverFirst').width - 2);
      expect(cover().width, greaterThan(classicCover));
      await pumpLayout(tester, layout: 'upNext');
      expect(find.byType(CoverArtImage), findsNWidgets(3));
      await pumpLayout(tester, layout: 'justTheMusic');
      expect(find.byType(CoverArtImage), findsOneWidget);
    });

    testWidgets('an unknown stored layout draws Classic', (tester) async {
      await pumpLayout(tester, layout: 'sideways');
      expect(find.text('Classic'), findsOneWidget);
      expect(schematic('classic'), findsOneWidget);
    });

    testWidgets('the backdrop follows Now Playing Background', (tester) async {
      final artwork = find.byKey(
        const ValueKey<String>('nowPlayingLayoutArtworkBackdrop'),
      );
      Finder wash() =>
          find.byKey(const ValueKey<String>('nowPlayingSurfaceTint'));
      BoxDecoration decoration() =>
          tester.widget<AnimatedContainer>(wash()).decoration! as BoxDecoration;
      await pumpLayout(tester, background: 'tinted');
      expect(artwork, findsNothing);
      expect(decoration().gradient, isNotNull);
      await pumpLayout(tester, background: 'artwork');
      expect(artwork, findsOneWidget);
      await pumpLayout(tester, background: 'plain');
      expect(artwork, findsNothing);
      expect(decoration().gradient, isNull);
    });

    testWidgets('a change fades unless Reduce Motion is on', (tester) async {
      Duration fade() => tester
          .widget<AnimatedSwitcher>(
            find.descendant(
              of: find.byType(NowPlayingLayoutPreviewStage),
              matching: find.byType(AnimatedSwitcher),
            ),
          )
          .duration;
      await pumpLayout(tester, reduced: true);
      expect(fade(), Duration.zero);
      await pumpLayout(tester, reduced: false);
      expect(fade(), isNot(Duration.zero));
    });
  });

  group('Density stage', () {
    Future<void> pumpDensity(
      WidgetTester tester,
      NavisDensity density, {
      bool reduced = false,
    }) => pumpStage(
      tester,
      const DensityRowsPreviewStage(),
      reduced: reduced,
      overrides: <Override>[densityProvider.overrideWithValue(density)],
    );

    final row = find.byKey(const ValueKey<String>('densityPreviewRow-0'));

    testWidgets('compact rows are shorter and show more of them', (
      tester,
    ) async {
      await pumpDensity(tester, NavisDensity.comfortable);
      final roomy = tester.getSize(row).height;
      final roomyCover = tester.getSize(find.byType(CoverArtImage).first);
      await pumpDensity(tester, NavisDensity.compact);
      // The rows ease to their new height.
      await tester.pump(const Duration(milliseconds: 300));
      final tight = tester.getSize(row).height;
      final tightCover = tester.getSize(find.byType(CoverArtImage).first);
      // Same drawing scale: the rows keep the real 64 : 52 and 48 : 40.
      expect(tight / roomy, closeTo(52 / 64, 0.001));
      expect(tightCover.width / roomyCover.width, closeTo(40 / 48, 0.001));
      expect(find.byType(CoverArtImage), findsNWidgets(4));
    });

    testWidgets('rows resize at once when Reduce Motion is on', (tester) async {
      await pumpDensity(tester, NavisDensity.comfortable, reduced: true);
      expect(tester.widget<AnimatedContainer>(row).duration, Duration.zero);
      await pumpDensity(tester, NavisDensity.comfortable);
      expect(
        tester.widget<AnimatedContainer>(row).duration,
        isNot(Duration.zero),
      );
    });
  });

  group('Grid stage', () {
    Future<void> pumpGrid(
      WidgetTester tester, {
      GridArtworkSize size = GridArtworkSize.auto,
      String artists = 'grid',
    }) => pumpStage(
      tester,
      const GridPreviewStage(),
      reduced: true,
      overrides: <Override>[
        gridArtworkSizeProvider.overrideWithValue(size),
        artistViewModeProvider.overrideWithValue(artists),
      ],
    );

    int perRow(WidgetTester tester, String key) {
      final column = tester.widget<Column>(find.byKey(ValueKey<String>(key)));
      return ((column.children.first) as Row).children.length;
    }

    testWidgets('tiles per row follow Artwork Size', (tester) async {
      // The test window is 800 dp wide: the pane the Library would get there.
      final pane = 800 - 2 * ContentLayout.padding(800);
      for (final size in GridArtworkSize.values) {
        await pumpGrid(tester, size: size);
        expect(
          perRow(tester, 'gridPreviewAlbums'),
          ContentLayout.albums(pane, size).columns,
          reason: size.name,
        );
        expect(
          perRow(tester, 'gridPreviewArtists'),
          ContentLayout.artists(pane, size).columns,
          reason: size.name,
        );
      }
      await pumpGrid(tester, size: GridArtworkSize.small);
      final small = perRow(tester, 'gridPreviewAlbums');
      await pumpGrid(tester, size: GridArtworkSize.large);
      expect(small, greaterThan(perRow(tester, 'gridPreviewAlbums')));
    });

    testWidgets('Artist View Mode swaps avatars for list rows', (tester) async {
      await pumpGrid(tester);
      expect(
        find.byKey(const ValueKey<String>('gridPreviewArtists')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('gridPreviewArtistList')),
        findsNothing,
      );
      await pumpGrid(tester, artists: 'list');
      expect(
        find.byKey(const ValueKey<String>('gridPreviewArtists')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('gridPreviewArtistList')),
        findsOneWidget,
      );
    });
  });

  group('Colors stages', () {
    Future<void> pumpColors(
      WidgetTester tester,
      Widget stage, {
      ThemeData? theme,
      Size size = const Size(358, 140),
      double textScale = 1,
      bool reduced = false,
      List<Override> overrides = const <Override>[],
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...withTestDatabase(database), ...overrides],
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: testTheme(
              theme ?? buildLightTheme(defaultColorSchemeSeedColor),
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: reduced,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox.fromSize(size: size, child: stage),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    final themes =
        <String, ThemeData Function(Color, {NavisColorStyle style, bool flat})>{
          'light': buildLightTheme,
          'oled': buildOledTheme,
        };

    for (final MapEntry(key: name, value: build) in themes.entries) {
      for (final seed in <Color>[Colors.teal, Colors.deepOrange]) {
        testWidgets(
          'Mini screen follows the $name theme and seed ${seed.toARGB32().toRadixString(16)}',
          (tester) async {
            final theme = build(seed);
            await pumpColors(
              tester,
              const MiniScreenPreviewStage(),
              theme: theme,
            );
            final play = tester.widget<DecoratedBox>(
              find.byKey(const ValueKey<String>('miniScreenPlay')),
            );
            expect(
              (play.decoration as BoxDecoration).color,
              theme.colorScheme.primary,
            );
            final surface = tester.widget<DecoratedBox>(
              find.byKey(const ValueKey<String>('miniScreenSurface')),
            );
            expect(
              (surface.decoration as BoxDecoration).color,
              theme.scaffoldBackgroundColor,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('Mini screen: OLED paints a black surface', (tester) async {
      await pumpColors(
        tester,
        const MiniScreenPreviewStage(),
        theme: buildOledTheme(Colors.teal),
      );
      final surface = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey<String>('miniScreenSurface')),
      );
      expect((surface.decoration as BoxDecoration).color, Colors.black);
    });

    testWidgets('both stages build in every colour style, mode and flat text', (
      tester,
    ) async {
      for (final style in NavisColorStyle.values) {
        for (final build in themes.values) {
          for (final flat in <bool>[false, true]) {
            for (final stage in <Widget>[
              const MiniScreenPreviewStage(),
              const AlbumArtShadePreviewStage(),
            ]) {
              await pumpColors(
                tester,
                stage,
                theme: build(Colors.teal, style: style, flat: flat),
              );
              expect(
                tester.takeException(),
                isNull,
                reason: '${stage.runtimeType} ${style.name} flat=$flat',
              );
            }
          }
        }
      }
    });

    testWidgets('Mini screen shows the real title, artist, tiles and dock', (
      tester,
    ) async {
      await pumpColors(tester, const MiniScreenPreviewStage());
      expect(find.text('Low Tide'), findsOneWidget);
      expect(find.text('M. Vey'), findsWidgets);
      expect(find.byType(AlbumCardContent), findsNWidgets(2));
      expect(find.byType(MiniDockCard), findsOneWidget);
    });

    // Legibility numbers: the title's drawn height after the FittedBox scale.
    for (final (width, minHeight) in <(double, double)>[(358, 13), (288, 13)]) {
      testWidgets('Mini screen title stays legible in a $width dp band', (
        tester,
      ) async {
        await pumpColors(
          tester,
          const MiniScreenPreviewStage(),
          size: Size(width, 140),
        );
        final title = tester.getRect(
          find.byKey(const ValueKey<String>('miniScreenTitle')),
        );
        expect(title.height, greaterThanOrEqualTo(minHeight));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'text scale 2 changes nothing: no overflow, stage text clamped',
      (tester) async {
        final title = find.byKey(const ValueKey<String>('miniScreenTitle'));
        await pumpColors(tester, const MiniScreenPreviewStage());
        final base = tester.getRect(title);
        await pumpColors(tester, const MiniScreenPreviewStage(), textScale: 2);
        expect(tester.getRect(title), base);
        await pumpColors(
          tester,
          const AlbumArtShadePreviewStage(),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
      },
    );

    group('Album Art Shade stage', () {
      final dark = find.byKey(const ValueKey<String>('albumCardDarkShade'));
      final layer = find.byKey(const ValueKey<String>('albumCardCaptionLayer'));
      Future<void> pumpShade(
        WidgetTester tester,
        AlbumTitleShade mode, {
        ThemeData? theme,
        bool reduced = false,
      }) => pumpColors(
        tester,
        const AlbumArtShadePreviewStage(),
        theme: theme,
        reduced: reduced,
        overrides: <Override>[
          albumTitleShadeModeProvider.overrideWithValue(mode),
        ],
      );

      testWidgets('three tiles with the real caption for each shade', (
        tester,
      ) async {
        await pumpShade(tester, AlbumTitleShade.classic);
        expect(find.byType(AlbumCardContent), findsNWidgets(3));
        expect(dark, findsNWidgets(3));
        await pumpShade(tester, AlbumTitleShade.dark);
        await tester.pump(const Duration(seconds: 1));
        expect(dark, findsNothing);
        expect(layer, findsNothing);
        expect(find.text('Low Tide'), findsOneWidget);
        await pumpShade(tester, AlbumTitleShade.color);
        await tester.pump(const Duration(seconds: 1));
        expect(layer, findsNWidgets(3));
        expect(tester.takeException(), isNull);
      });

      testWidgets('Flat text over artwork puts the caption under the cover', (
        tester,
      ) async {
        await pumpShade(
          tester,
          AlbumTitleShade.classic,
          theme: buildLightTheme(defaultColorSchemeSeedColor, flat: true),
        );
        expect(dark, findsNothing);
        expect(
          find.byKey(const ValueKey<String>('albumCardCaptionBelow')),
          findsNWidgets(3),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('a shade change fades, instant when Reduce Motion is on', (
        tester,
      ) async {
        Duration fade() => tester
            .widget<AnimatedSwitcher>(
              find.descendant(
                of: find.byType(AlbumArtShadePreviewStage),
                matching: find.byType(AnimatedSwitcher),
              ),
            )
            .duration;
        await pumpShade(tester, AlbumTitleShade.classic, reduced: true);
        expect(fade(), Duration.zero);
        await pumpShade(tester, AlbumTitleShade.classic);
        expect(fade(), isNot(Duration.zero));
      });
    });
  });
}
