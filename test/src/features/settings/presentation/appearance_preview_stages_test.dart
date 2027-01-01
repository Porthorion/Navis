import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../../../../helpers/adaptive_test_harness.dart';

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_section_count_provider.dart';
import 'package:navis/src/features/settings/domain/album_title_shade.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

/// The drawn sample covers (a private widget, so found by its key).
Finder sampleCover() => find.byKey(const ValueKey<String>('sampleCover'));

class _Shape extends Notifier<String> {
  @override
  String build() => 'rounded';

  void set(String shape) => state = shape;
}

final _shape = NotifierProvider<_Shape, String>(_Shape.new);
final _miniShape = NotifierProvider<_Shape, String>(_Shape.new);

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
    double textScale = 1,
    List<Override> overrides = const <Override>[],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...withTestDatabase(database),
          coverArtShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          artistCardShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          nowPlayingArtShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          miniPlayerArtShapeProvider.overrideWith(
            (ref) => ref.watch(_miniShape),
          ),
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
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced,
              textScaler: TextScaler.linear(textScale),
            ),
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

  const stages = <Widget>[
    ShapesPreviewStage(),
    ArtGridPreviewStage(),
    NowPlayingArtPreviewStage(),
    FlatPreviewStage(),
    MiniPlayerPreviewStage(),
    DensityRowsPreviewStage(),
    GridPreviewStage(),
    NowPlayingLayoutPreviewStage(),
    MiniScreenPreviewStage(),
    AlbumArtShadePreviewStage(),
    SongTitlesPreviewStage(),
    HomeSectionsPreviewStage(),
  ];

  testWidgets('every stage builds in a frame-sized box without overflow', (
    tester,
  ) async {
    for (final stage in stages) {
      await pumpStage(tester, stage);
      expect(tester.takeException(), isNull, reason: '${stage.runtimeType}');
    }
  });

  testWidgets('no stage shows a CoverArtImage placeholder', (tester) async {
    for (final stage in stages) {
      await pumpStage(tester, stage);
      expect(
        find.byType(CoverArtImage),
        findsNothing,
        reason: '${stage.runtimeType} draws a grey placeholder',
      );
    }
  });

  testWidgets('no stage draws an outlined tray', (tester) async {
    for (final stage in stages) {
      await pumpStage(tester, stage);
      // A tray is outlined on all four sides; the docked mini player's top
      // hairline is a divider, not a tray.
      final outlined = find.byWidgetPredicate((w) {
        if (w is! DecoratedBox) return false;
        final decoration = w.decoration;
        return decoration is BoxDecoration &&
            decoration.border is Border &&
            (decoration.border! as Border).isUniform;
      });
      expect(outlined, findsNothing, reason: '${stage.runtimeType}');
    }
  });

  testWidgets('circle setting clips the sample cover to an oval', (
    tester,
  ) async {
    BoxDecoration decoration(int i) =>
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: sampleCover().at(i),
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    await pumpStage(tester, const GridPreviewStage());
    final count = sampleCover().evaluate().length;
    expect(count, greaterThan(1));
    for (var i = 0; i < count; i++) {
      expect(decoration(i).shape, BoxShape.rectangle);
      expect(decoration(i).borderRadius, isNotNull);
    }
    ProviderScope.containerOf(tester.element(find.byType(GridPreviewStage)))
        .read(_shape.notifier)
        .set('circle');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < count; i++) {
      expect(decoration(i).shape, BoxShape.circle, reason: 'cover $i');
    }
  });

  testWidgets('sample covers are filled and neighbouring tiles differ', (
    tester,
  ) async {
    await pumpStage(tester, const GridPreviewStage());
    Gradient? gradient(int i) =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: sampleCover().at(i),
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .gradient;
    expect(gradient(0), isNotNull);
    expect(gradient(0)!.colors.first, isNot(gradient(1)!.colors.first));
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
      matching: sampleCover(),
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
        // Only the Now Playing cover switches: the mini player card in the
        // stage follows Mini Player Art Shape.
        expect(shapes, reduced ? findsNWidgets(2) : findsNWidgets(3));
        await tester.pump(const Duration(milliseconds: 150));
        expect(shapes, findsNWidgets(2));
      });
    }
  });

  group('mini player art shape (OW1b)', () {
    double radius(WidgetTester tester) {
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

    ProviderContainer containerOf(WidgetTester tester, Type stage) =>
        ProviderScope.containerOf(tester.element(find.byType(stage)));

    testWidgets('the card in the Cover Shape stage follows Mini Player Art '
        'Shape, not Now Playing', (tester) async {
      await pumpStage(tester, const NowPlayingArtPreviewStage(), reduced: true);
      expect(radius(tester), 16);
      final container = containerOf(tester, NowPlayingArtPreviewStage);
      container.read(_shape.notifier).set('circle');
      await tester.pump();
      await tester.pump();
      expect(radius(tester), 16);
      container.read(_miniShape.notifier).set('circle');
      await tester.pump();
      await tester.pump();
      expect(radius(tester), 32);
      expect(find.text('Mini Player'), findsOneWidget);
    });

    testWidgets('the Mini Player stage follows Mini Player Art Shape', (
      tester,
    ) async {
      await pumpStage(tester, const MiniPlayerPreviewStage(), reduced: true);
      final container = containerOf(tester, MiniPlayerPreviewStage);
      container.read(_shape.notifier).set('circle');
      await tester.pump();
      await tester.pump();
      expect(radius(tester), 16);
      container.read(_miniShape.notifier).set('circle');
      await tester.pump();
      await tester.pump();
      expect(radius(tester), 32);
    });

    testWidgets('the Mini screen stage card follows Mini Player Art Shape, '
        'its Now Playing cover follows Now Playing', (tester) async {
      await pumpStage(tester, const MiniScreenPreviewStage(), reduced: true);
      final container = containerOf(tester, MiniScreenPreviewStage);
      container.read(_shape.notifier).set('circle');
      await tester.pump();
      await tester.pump();
      expect(radius(tester), 16);
      container.read(_miniShape.notifier).set('square');
      await tester.pump();
      await tester.pump();
      expect(radius(tester), 8);
    });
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
      final cover = tester.getCenter(sampleCover());
      expect(tester.getCenter(painter<MiniProgressRingPainter>()), cover);
    });

    testWidgets('floating and compact differ in shape', (tester) async {
      double ratio() {
        final card = tester.getSize(find.byType(MiniDockCard));
        return card.height / card.width;
      }

      await pumpMini(tester, progress: 'off');
      expect(ratio(), closeTo(64 / 200, 0.001));
      await pumpMini(tester, style: 'compact', progress: 'off');
      expect(ratio(), closeTo(56 / 200, 0.001));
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

  // #1405: the Navigation and Mini Player sections draw the phone's bottom as
  // the shell does, from the live settings.
  group('Phone bottom stage', () {
    Future<void> pumpBottom(
      WidgetTester tester, {
      String nav = 'floating',
      String labels = 'labels',
      String separation = 'none',
      String mini = 'floating',
      String progress = 'off',
      Size viewport = const Size(390, 844),
    }) {
      setAdaptiveTestViewport(tester, viewport);
      return pumpStage(
        tester,
        const MiniPlayerPreviewStage(),
        reduced: true,
        overrides: <Override>[
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                navBarStyle: nav,
                floatingNavLabels: labels,
                playerSeparation: separation,
                miniPlayerStyle: mini,
                miniPlayerProgress: progress,
              ),
            ),
          ),
        ],
      );
    }

    final bar = find.byType(ShellNavBar);
    // Only the Floating bar draws a card of its own around the bar.
    final floatingCard = find.descendant(
      of: bar,
      matching: find.byType(MiniDockCard),
    );
    ShellNavBar drawnBar(WidgetTester tester) =>
        tester.widget<ShellNavBar>(bar);
    final dot = find.byKey(const ValueKey<String>('navIconOnlyDot'));
    final plate = find.byKey(const ValueKey<String>('mergedDockPlate'));
    final divider = find.byKey(const ValueKey<String>('mergedDockDivider'));
    final merged = find.byKey(const ValueKey<String>('phoneBottomMerged'));
    NavigationDestinationLabelBehavior labelBehavior(WidgetTester tester) =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).labelBehavior!;
    const shown = NavigationDestinationLabelBehavior.alwaysShow;
    const hidden = NavigationDestinationLabelBehavior.alwaysHide;
    const selectedOnly = NavigationDestinationLabelBehavior.onlyShowSelected;

    testWidgets('only the phone draws a nav bar', (tester) async {
      await pumpBottom(tester);
      expect(bar, findsOneWidget);
      await pumpBottom(tester, viewport: const Size(1280, 800));
      expect(bar, findsNothing);
      expect(find.byType(MiniDockCard), findsOneWidget);
    });

    testWidgets('Nav Bar Style: each value draws its own bar', (tester) async {
      await pumpBottom(tester, nav: 'docked', mini: 'docked');
      expect(drawnBar(tester).style, NavBarStyle.docked);
      expect(dot, findsNothing);
      expect(labelBehavior(tester), shown);
      expect(tester.getSize(find.byType(NavigationBar)).height, 56);
      expect(floatingCard, findsNothing);

      await pumpBottom(tester, nav: 'floating', mini: 'docked');
      expect(drawnBar(tester).style, NavBarStyle.floating);
      expect(labelBehavior(tester), shown);
      expect(floatingCard, findsOneWidget);
      // The Floating bar is inset from both sides of the phone.
      final floating = tester.getRect(floatingCard);
      final screen = tester.getRect(find.byType(ShellNavBar));
      expect(
        floating.left - screen.left,
        closeTo(12 * floating.width / 264, 1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Nav Bar Labels: icon only, labels or classic, both styles', (
      tester,
    ) async {
      for (final nav in <String>['floating', 'docked']) {
        await pumpBottom(tester, nav: nav, labels: 'labels');
        expect(labelBehavior(tester), shown, reason: nav);
        expect(dot, findsNothing, reason: nav);
        expect(drawnBar(tester).labels, 'labels', reason: nav);
        final withLabels = tester.getSize(bar).height;

        await pumpBottom(tester, nav: nav, labels: 'icons');
        expect(labelBehavior(tester), hidden, reason: nav);
        expect(dot, findsOneWidget, reason: nav);
        expect(drawnBar(tester).labels, 'icons', reason: nav);
        expect(tester.getSize(bar).height, lessThan(withLabels), reason: nav);

        await pumpBottom(tester, nav: nav, labels: 'classic');
        expect(labelBehavior(tester), selectedOnly, reason: nav);
        expect(dot, findsNothing, reason: nav);
        expect(tester.getSize(bar).height, withLabels, reason: nav);
      }
    });

    testWidgets('Player Separation: divider, plate or none inside one '
        'object', (tester) async {
      await pumpBottom(tester, separation: 'none');
      expect(merged, findsOneWidget);
      expect(plate, findsNothing);
      expect(divider, findsNothing);

      await pumpBottom(tester, separation: 'divider');
      expect(divider, findsOneWidget);
      expect(plate, findsNothing);

      await pumpBottom(tester, separation: 'plate');
      expect(plate, findsOneWidget);
      expect(divider, findsNothing);

      // The divider sits where the rows meet: the player row above the bar.
      await pumpBottom(tester, separation: 'divider');
      expect(
        tester.getRect(divider).top,
        closeTo(tester.getRect(find.byType(NavigationBar)).top, 1),
      );

      // Compact merges too; the shell gives the player row 56 dp then.
      await pumpBottom(tester, separation: 'plate', mini: 'compact');
      expect(merged, findsOneWidget);
      expect(plate, findsOneWidget);
    });

    testWidgets('no merged object (and no separation) unless the shell '
        'merges', (tester) async {
      for (final (nav, mini) in <(String, String)>[
        ('docked', 'floating'),
        ('docked', 'compact'),
      ]) {
        await pumpBottom(tester, nav: nav, mini: mini, separation: 'plate');
        expect(merged, findsNothing, reason: '$nav + $mini');
        expect(plate, findsNothing, reason: '$nav + $mini');
        expect(divider, findsNothing, reason: '$nav + $mini');
      }
    });

    testWidgets('Mini Player Style: floating card, compact card, docked '
        'strip', (tester) async {
      MiniDockCard playerCard() => tester.widget<MiniDockCard>(
        find.ancestor(
          of: find.byIcon(Icons.play_arrow),
          matching: find.byType(MiniDockCard),
        ),
      );

      await pumpBottom(tester, nav: 'docked', mini: 'floating');
      expect(playerCard().flat, isFalse);
      final floating = tester.getSize(
        find.ancestor(
          of: find.byIcon(Icons.play_arrow),
          matching: find.byType(MiniDockCard),
        ),
      );

      await pumpBottom(tester, nav: 'docked', mini: 'compact');
      expect(playerCard().flat, isFalse);
      final compact = tester.getSize(
        find.ancestor(
          of: find.byIcon(Icons.play_arrow),
          matching: find.byType(MiniDockCard),
        ),
      );
      expect(compact.height, lessThan(floating.height));
      expect(compact.width, floating.width);

      await pumpBottom(tester, nav: 'docked', mini: 'docked');
      expect(playerCard().flat, isTrue);
      final docked = tester.getSize(
        find.ancestor(
          of: find.byIcon(Icons.play_arrow),
          matching: find.byType(MiniDockCard),
        ),
      );
      // A strip runs edge to edge, the cards leave the side margins.
      expect(docked.width, greaterThan(floating.width));
      expect(docked.width, tester.getSize(bar).width);
    });

    testWidgets('the progress mark is kept in every bottom', (tester) async {
      for (final (nav, mini) in <(String, String)>[
        ('floating', 'floating'),
        ('docked', 'compact'),
        ('docked', 'docked'),
      ]) {
        await pumpBottom(tester, nav: nav, mini: mini, progress: 'ring');
        expect(
          find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is MiniProgressRingPainter,
          ),
          findsOneWidget,
          reason: '$nav + $mini',
        );
      }
    });

    testWidgets('every combination builds without overflow', (tester) async {
      for (final nav in AppSettingsModel.navBarStyles) {
        for (final labels in AppSettingsModel.floatingNavLabelModes) {
          for (final separation in AppSettingsModel.playerSeparations) {
            for (final mini in AppSettingsModel.miniPlayerStyles) {
              await pumpBottom(
                tester,
                nav: nav,
                labels: labels,
                separation: separation,
                mini: mini,
                progress: 'edgeLine',
              );
              expect(
                tester.takeException(),
                isNull,
                reason: '$nav $labels $separation $mini',
              );
            }
          }
        }
      }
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
        'coverFirst': 'Modern',
        'upNext': "Up Next",
      };
      for (final MapEntry(:key, :value) in names.entries) {
        await pumpLayout(tester, layout: key);
        expect(find.text(value), findsOneWidget, reason: key);
        expect(schematic(key), findsOneWidget, reason: key);
        expect(tester.takeException(), isNull, reason: key);
      }
    });

    testWidgets('layouts differ: Modern fills the width, What\'s Next adds '
        'rows', (tester) async {
      Size cover() => tester.getSize(sampleCover().first);
      Size phone(String layout) => tester.getSize(schematic(layout));
      await pumpLayout(tester, layout: 'classic');
      final classicCover = cover().width;
      await pumpLayout(tester, layout: 'coverFirst');
      expect(cover().width, phone('coverFirst').width - 2);
      expect(cover().width, greaterThan(classicCover));
      await pumpLayout(tester, layout: 'upNext');
      expect(sampleCover(), findsNWidgets(3));
    });

    testWidgets('a phone draws a stored upNext as Modern', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await pumpLayout(tester, layout: 'upNext');
      expect(find.text('Modern'), findsOneWidget);
      expect(schematic('coverFirst'), findsOneWidget);
      expect(schematic('upNext'), findsNothing);
    });

    testWidgets('a retired or unknown stored layout draws Modern', (
      tester,
    ) async {
      await pumpLayout(tester, layout: 'justTheMusic');
      expect(find.text('Modern'), findsOneWidget);
      expect(schematic('coverFirst'), findsOneWidget);
      await pumpLayout(tester, layout: 'sideways');
      expect(find.text('Modern'), findsOneWidget);
      expect(schematic('coverFirst'), findsOneWidget);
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

    testWidgets('Flat Now Playing draws no blurred backdrop and no card '
        'shadow (#1880)', (tester) async {
      for (final effect in NowPlayingCardEffect.values) {
        for (final (flat, nowPlaying) in const <(bool, bool)>[
          (false, true),
          (true, false),
          (true, true),
        ]) {
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpStage(
            tester,
            const NowPlayingLayoutPreviewStage(),
            reduced: true,
            flat: flat,
            flatAreas: FlatAreas(nowPlaying: nowPlaying),
            overrides: <Override>[
              appSettingsProvider.overrideWithValue(
                AsyncData(
                  const AppSettingsModel.defaults().copyWith(
                    nowPlayingBackground: NowPlayingBackground.artwork,
                    nowPlayingFullCover: true,
                    nowPlayingCardEffect: effect,
                  ),
                ),
              ),
            ],
          );
          final gone = flat && nowPlaying;
          expect(
            find.byKey(
              const ValueKey<String>('nowPlayingLayoutArtworkBackdrop'),
            ),
            gone ? findsNothing : findsOneWidget,
          );
          final decoration =
              tester
                      .widget<DecoratedBox>(
                        find.byKey(
                          const ValueKey<String>(
                            'nowPlayingLayoutFullCoverCard',
                          ),
                        ),
                      )
                      .decoration
                  as BoxDecoration;
          expect(decoration.boxShadow, hasLength(gone ? 0 : 1));
        }
      }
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

  group('Now Playing options stage (#1405)', () {
    Future<void> pumpOptions(
      WidgetTester tester, {
      String layout = 'coverFirst',
      String waveformSeekBar = 'always',
      String waveformStyle = 'bars',
      bool handle = false,
      String titleAlign = 'center',
      bool fullCover = false,
      NowPlayingCardEffect effect = NowPlayingCardEffect.shadow,
      bool pushDown = false,
      Size viewport = const Size(390, 844),
      double textScale = 1,
    }) {
      setAdaptiveTestViewport(tester, viewport);
      return pumpStage(
        tester,
        const NowPlayingLayoutPreviewStage(),
        reduced: true,
        textScale: textScale,
        overrides: <Override>[
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                nowPlayingLayout: layout,
                waveformSeekBar: waveformSeekBar,
                waveformStyle: waveformStyle,
                waveformShowHandle: handle,
                nowPlayingTitleAlign: titleAlign,
                nowPlayingFullCover: fullCover,
                nowPlayingCardEffect: effect,
                nowPlayingPushStatusBar: pushDown,
              ),
            ),
          ),
        ],
      );
    }

    final seekLine = find.byKey(const ValueKey<String>('nowPlayingLayoutSeek'));
    final slider = find.descendant(of: seekLine, matching: find.byType(Slider));
    SliderThemeData sliderTheme(WidgetTester tester) =>
        SliderTheme.of(tester.element(slider));
    WaveformTrackShape track(WidgetTester tester) =>
        sliderTheme(tester).trackShape! as WaveformTrackShape;
    final card = find.byKey(
      const ValueKey<String>('nowPlayingLayoutFullCoverCard'),
    );
    final strip = find.byKey(
      const ValueKey<String>('nowPlayingLayoutStatusStrip'),
    );
    final modernCover = find.descendant(
      of: find.byKey(const ValueKey<String>('nowPlayingLayoutCoverBand')),
      matching: sampleCover(),
    );
    Finder phone() => find.byKey(
      const ValueKey<String>('nowPlayingLayoutSchematic-coverFirst'),
    );

    testWidgets('Waveform Seek Bar: On draws the real waveform shape, Off a '
        'plain bar', (tester) async {
      await pumpOptions(tester);
      expect(slider, findsOneWidget);
      expect(track(tester).peaks, isNotNull);
      expect(track(tester).bars, kWaveformBarsPhone);
      await pumpOptions(tester, waveformSeekBar: 'off');
      expect(slider, findsNothing);
      expect(seekLine, findsOneWidget);
    });

    testWidgets('Waveform Style: each value reaches the track', (tester) async {
      for (final style in const ['bars', 'mirrored', 'smooth']) {
        await pumpOptions(tester, waveformStyle: style);
        expect(track(tester).style, style);
      }
    });

    testWidgets('Show Seek Handle shows or hides the playhead', (tester) async {
      await pumpOptions(tester, handle: true);
      expect(sliderTheme(tester).thumbShape, isA<PlayheadThumbShape>());
      await pumpOptions(tester);
      expect(sliderTheme(tester).thumbShape, SliderComponentShape.noThumb);
    });

    testWidgets('the waveform row is taller than the plain bar', (
      tester,
    ) async {
      await pumpOptions(tester);
      final wave = tester.getSize(seekLine).height;
      await pumpOptions(tester, waveformSeekBar: 'off');
      expect(wave, greaterThan(tester.getSize(seekLine).height));
    });

    testWidgets('Title Alignment: Aligned moves the title bars to the start', (
      tester,
    ) async {
      final title = find.byKey(const ValueKey<String>('nowPlayingLayoutTitle'));
      double gap() =>
          tester.getTopLeft(title).dx - tester.getTopLeft(phone()).dx;
      double bar() => tester
          .getTopLeft(
            find.descendant(of: title, matching: find.byType(Container)).first,
          )
          .dx;
      await pumpOptions(tester);
      final centred = bar() - tester.getTopLeft(title).dx;
      expect(centred, greaterThan(0));
      await pumpOptions(tester, titleAlign: 'start');
      expect(bar() - tester.getTopLeft(title).dx, 0);
      expect(gap(), greaterThan(0));
    });

    testWidgets('Show Full Cover: the cover becomes an inset card', (
      tester,
    ) async {
      await pumpOptions(tester);
      expect(card, findsNothing);
      final edgeToEdge = tester.getSize(modernCover.first).width;
      await pumpOptions(tester, fullCover: true);
      expect(card, findsOneWidget);
      expect(tester.getSize(modernCover.first).width, lessThan(edgeToEdge));
    });

    testWidgets('Card Effect: Shadow is black, Glow takes the cover colour', (
      tester,
    ) async {
      BoxShadow shadow() =>
          (tester.widget<DecoratedBox>(card).decoration as BoxDecoration)
              .boxShadow!
              .single;
      await pumpOptions(tester, fullCover: true);
      expect(shadow().color.withValues(alpha: 1), const Color(0xFF000000));
      expect(shadow().offset, isNot(Offset.zero));
      final shadowBlur = shadow().blurRadius;
      await pumpOptions(
        tester,
        fullCover: true,
        effect: NowPlayingCardEffect.glow,
      );
      expect(
        shadow().color.withValues(alpha: 1),
        isNot(const Color(0xFF000000)),
      );
      expect(shadow().offset, Offset.zero);
      expect(shadow().blurRadius, isNot(shadowBlur));
    });

    testWidgets('Card Effect shows nothing without Show Full Cover', (
      tester,
    ) async {
      await pumpOptions(tester, effect: NowPlayingCardEffect.glow);
      expect(card, findsNothing);
    });

    testWidgets(
      'Push Status Bar Down: a strip, and the cover starts below it',
      (tester) async {
        await pumpOptions(tester);
        expect(strip, findsNothing);
        expect(
          find.byKey(const ValueKey<String>('nowPlayingLayoutStatusBar')),
          findsOneWidget,
        );
        final top = tester.getTopLeft(modernCover.first).dy;
        await pumpOptions(tester, pushDown: true);
        expect(strip, findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('nowPlayingLayoutStatusBar')),
          findsOneWidget,
        );
        final stripBottom = tester.getBottomLeft(strip).dy;
        expect(
          tester.getTopLeft(modernCover.first).dy,
          greaterThanOrEqualTo(stripBottom),
        );
        expect(tester.getTopLeft(modernCover.first).dy, greaterThan(top));
      },
    );

    testWidgets('Modern-only options leave Classic alone', (tester) async {
      await pumpOptions(
        tester,
        layout: 'classic',
        fullCover: true,
        pushDown: true,
      );
      expect(card, findsNothing);
      expect(strip, findsNothing);
    });

    testWidgets('the desktop column ignores the phone-only options', (
      tester,
    ) async {
      await pumpOptions(
        tester,
        viewport: const Size(1280, 800),
        fullCover: true,
        pushDown: true,
        titleAlign: 'start',
      );
      expect(card, findsNothing);
      expect(strip, findsNothing);
      expect(
        find.byKey(const ValueKey<String>('nowPlayingLayoutStatusBar')),
        findsNothing,
      );
      // The waveform is an app-wide setting: the desktop draws it too.
      expect(slider, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a 2x text scale keeps the schematic size', (tester) async {
      await pumpOptions(tester, fullCover: true, pushDown: true, handle: true);
      final normal = tester.getSize(phone());
      await pumpOptions(
        tester,
        fullCover: true,
        pushDown: true,
        handle: true,
        textScale: 2,
      );
      expect(tester.getSize(phone()), normal);
      expect(tester.takeException(), isNull);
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
      final roomyCover = tester.getSize(sampleCover().first);
      await pumpDensity(tester, NavisDensity.compact);
      // The rows ease to their new height.
      await tester.pump(const Duration(milliseconds: 300));
      final tight = tester.getSize(row).height;
      final tightCover = tester.getSize(sampleCover().first);
      // Same drawing scale: the rows keep the real 64 : 52 and 48 : 40.
      expect(tight / roomy, closeTo(52 / 64, 0.001));
      expect(tightCover.width / roomyCover.width, closeTo(40 / 48, 0.001));
      expect(sampleCover(), findsNWidgets(4));
    });

    testWidgets('each row has its own cover colours', (tester) async {
      await pumpDensity(tester, NavisDensity.comfortable);
      final gradients = <Gradient?>{
        for (final cover in sampleCover().evaluate())
          ((find
                              .descendant(
                                of: find.byWidget(cover.widget),
                                matching: find.byType(DecoratedBox),
                              )
                              .evaluate()
                              .first
                              .widget
                          as DecoratedBox)
                      .decoration
                  as BoxDecoration)
              .gradient,
      };
      expect(gradients, hasLength(sampleCover().evaluate().length));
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
  group('Interface stages (G4)', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final counts = librarySectionCountProvider.overrideWith(
      (ref, section) => section == LibrarySection.albums ? 42 : null,
    );

    Finder inStage<T extends Widget>(Finder what) =>
        find.descendant(of: find.byType(T), matching: what);

    // Stream updates do not reach a pumped tree under fake async, so a change
    // is written first and the stage is built again on top of it.
    Future<void> write(
      WidgetTester tester,
      Future<void> Function(AppSettingsDao dao) change, {
      required Widget stage,
      List<Override> overrides = const <Override>[],
    }) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await database.appSettingsDao.getSettings();
        await change(database.appSettingsDao);
      });
      await pumpStage(tester, stage, overrides: overrides);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> pumpHome(
      WidgetTester tester,
      Future<void> Function(AppSettingsDao dao) change,
    ) => write(tester, change, stage: const HomeSectionsPreviewStage());

    List<String> homeTitles(WidgetTester tester) => <String>[
      for (final element
          in find
              .byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'homeStageSection-',
                    ),
              )
              .evaluate())
        (element.widget.key! as ValueKey<String>).value.substring(
          'homeStageSection-'.length,
        ),
    ];

    group('Home Sections', () {
      testWidgets('shows the first two sections Home shows, in its order', (
        tester,
      ) async {
        await pumpHome(tester, (_) async {});
        expect(homeTitles(tester), <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.quickPicks,
        ]);
        expect(
          find.byKey(const ValueKey<String>('homeStageFooter')),
          findsNothing,
        );
      });

      testWidgets('a new order changes the first title', (tester) async {
        await pumpHome(
          tester,
          (dao) => dao.updateHomeSectionOrder(
            jsonEncode(<String>[
              HomeSectionIds.madeForYou,
              ...HomeSectionIds.defaultOrder.where(
                (id) => id != HomeSectionIds.madeForYou,
              ),
            ]),
          ),
        );
        expect(homeTitles(tester).first, HomeSectionIds.madeForYou);
        expect(homeTitles(tester), hasLength(2));
      });

      testWidgets('a hidden section leaves the stage', (tester) async {
        await pumpHome(
          tester,
          (dao) => dao.updateHomeSectionsHidden(
            jsonEncode(<String>[HomeSectionIds.jumpBackIn]),
          ),
        );
        expect(homeTitles(tester), <String>[
          HomeSectionIds.quickPicks,
          HomeSectionIds.randomAlbums,
        ]);
      });

      testWidgets('a section whose page is off never shows, whatever its '
          'place in the order', (tester) async {
        await pumpHome(tester, (dao) async {
          await dao.updateHomeSectionOrder(
            jsonEncode(<String>[
              HomeSectionIds.browseByGenre,
              ...HomeSectionIds.defaultOrder.where(
                (id) => id != HomeSectionIds.browseByGenre,
              ),
            ]),
          );
          await dao.updateShowGenresPage(enabled: false);
        });
        expect(
          homeTitles(tester),
          isNot(contains(HomeSectionIds.browseByGenre)),
        );
        expect(homeTitles(tester), <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.quickPicks,
        ]);
        // Turning the page back on restores its place.
        await pumpHome(
          tester,
          (dao) => dao.updateShowGenresPage(enabled: true),
        );
        expect(homeTitles(tester).first, HomeSectionIds.browseByGenre);
      });

      testWidgets('Quick Actions is never drawn', (tester) async {
        await pumpHome(
          tester,
          (dao) => dao.updateHomeSectionOrder(
            jsonEncode(<String>[
              HomeSectionIds.quickActions,
              ...HomeSectionIds.defaultOrder,
            ]),
          ),
        );
        final ids = ProviderScope.containerOf(
          tester.element(find.byType(HomeSectionsPreviewStage)),
        ).read(visibleHomeSectionIdsProvider);
        expect(ids, isNot(contains(HomeSectionIds.quickActions)));
        expect(
          inStage<HomeSectionsPreviewStage>(
            find.text(l10n.homeSectionQuickActions),
          ),
          findsNothing,
        );
      });

      testWidgets('sections hidden by default stay out until the user '
          'saves a list', (tester) async {
        await pumpHome(tester, (_) async {});
        final ids = ProviderScope.containerOf(
          tester.element(find.byType(HomeSectionsPreviewStage)),
        ).read(visibleHomeSectionIdsProvider);
        for (final hidden in HomeSectionIds.defaultHidden) {
          expect(ids, isNot(contains(hidden)));
        }
        expect(ids, contains(HomeSectionIds.jumpBackIn));
      });

      testWidgets('every section hidden leaves only the footer', (
        tester,
      ) async {
        await pumpHome(
          tester,
          (dao) => dao.updateHomeSectionsHidden(
            jsonEncode(HomeSectionIds.defaultOrder),
          ),
        );
        expect(homeTitles(tester), isEmpty);
        expect(find.text(l10n.homeMoreShelvesFooter), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    group('Page Visibility', () {
      Future<void> pumpLibrary(
        WidgetTester tester,
        Future<void> Function(AppSettingsDao dao) change,
      ) => write(
        tester,
        change,
        stage: const LibraryPagesPreviewStage(),
        overrides: <Override>[counts],
      );

      List<Container> dashes(WidgetTester tester) => tester
          .widget<Row>(find.byKey(const ValueKey<String>('libraryStageDashes')))
          .children
          .cast<Container>();

      List<String> rows(WidgetTester tester) => <String>[
        for (final element
            in find
                .byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'libraryStageRow-',
                      ),
                )
                .evaluate())
          (element.widget.key! as ValueKey<String>).value.substring(
            'libraryStageRow-'.length,
          ),
      ];

      testWidgets('the phone tray is not outlined', (tester) async {
        await pumpLibrary(tester, (_) async {});
        final tray = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey<String>('libraryStagePhone')),
        );
        expect((tray.decoration as BoxDecoration).border, isNull);
      });

      testWidgets(
        'all seven pages on: seven rows, seven dashes, Albums first',
        (tester) async {
          await pumpLibrary(tester, (_) async {});
          expect(rows(tester), <String>[
            'albums',
            'liked',
            'artists',
            'genres',
            'playlists',
            'radio',
            'downloaded',
          ]);
          expect(dashes(tester), hasLength(7));
          expect(
            tester
                .widget<Text>(
                  find.byKey(const ValueKey<String>('libraryStageTitle')),
                )
                .data,
            l10n.libraryTabAlbums,
          );
          // The first dash is the accent, twice as long.
          final widths = dashes(tester)
              .map((d) => d.constraints?.maxWidth)
              .toList();
          expect(widths, <double>[16, 8, 8, 8, 8, 8, 8]);
          // A count shows where the provider has one, none where it is null.
          expect(find.text('42'), findsOneWidget);
        },
      );

      testWidgets('Genres off, then Radio off: the rows and dashes follow', (
        tester,
      ) async {
        await pumpLibrary(
          tester,
          (dao) => dao.updateShowGenresPage(enabled: false),
        );
        expect(rows(tester), hasLength(6));
        expect(rows(tester), isNot(contains('genres')));
        expect(dashes(tester), hasLength(6));
        await pumpLibrary(tester, (dao) async {
          await dao.updateShowGenresPage(enabled: false);
          await dao.updateShowRadioPage(enabled: false);
        });
        expect(rows(tester), <String>[
          'albums',
          'liked',
          'artists',
          'playlists',
          'downloaded',
        ]);
      });

      testWidgets('a new page order reorders the picker and the title', (
        tester,
      ) async {
        await pumpLibrary(
          tester,
          (dao) => dao.updateLibraryPageOrder(
            jsonEncode(<String>[
              'playlists',
              'albums',
              'liked',
              'artists',
              'genres',
              'radio',
            ]),
          ),
        );
        expect(rows(tester).first, 'playlists');
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('libraryStageTitle')),
              )
              .data,
          l10n.navPlaylists,
        );
      });

      testWidgets('one page left: one row, one dash', (tester) async {
        await pumpLibrary(tester, (dao) async {
          await dao.updateShowLikedPage(enabled: false);
          await dao.updateShowArtistsPage(enabled: false);
          await dao.updateShowGenresPage(enabled: false);
          await dao.updateShowPlaylistsPage(enabled: false);
          await dao.updateShowRadioPage(enabled: false);
          await dao.updateLibraryPageOrder(
            encodeLibraryPageOrder(
              defaultLibraryPageOrder,
              downloadedHidden: true,
            ),
          );
        });
        expect(rows(tester), <String>['albums']);
        expect(dashes(tester), hasLength(1));
      });
    });
  });
}
