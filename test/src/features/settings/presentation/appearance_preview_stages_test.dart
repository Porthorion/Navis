import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/providers/app_providers.dart';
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
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...withTestDatabase(database),
          coverArtShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          artistCardShapeProvider.overrideWith((ref) => ref.watch(_shape)),
          nowPlayingArtShapeProvider.overrideWith((ref) => ref.watch(_shape)),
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
    ]) {
      await pumpStage(tester, stage);
      expect(tester.takeException(), isNull, reason: '${stage.runtimeType}');
    }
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
}
