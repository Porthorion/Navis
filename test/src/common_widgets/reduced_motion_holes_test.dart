import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/features/library/presentation/artist_virtual_playlist_artwork.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

void _reduceMotion(WidgetTester tester, {required bool on}) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: on);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

// The collage reads settings, which would otherwise open the real database.
late NavisDatabase _database;

Widget _app(Widget home) => ProviderScope(
  overrides: withTestDatabase(
    _database,
    overrides: [subsonicApiProvider.overrideWith((_) => null)],
  ),
  child: MaterialApp(
    theme: testTheme(),
    home: Scaffold(body: home),
  ),
);

void main() {
  setUp(() => _database = createTestDatabase());
  tearDown(() => _database.close());

  for (final reduce in [false, true]) {
    testWidgets('shimmer loops only without reduced motion (reduce=$reduce)', (
      tester,
    ) async {
      _reduceMotion(tester, on: reduce);
      await tester.pumpWidget(_app(const ShimmerPlaceholder()));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, !reduce);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('virtual playlist collage rotates only without reduced motion '
        '(reduce=$reduce)', (tester) async {
      _reduceMotion(tester, on: reduce);
      await tester.pumpWidget(
        _app(
          const ArtistVirtualPlaylistArtwork(
            coverArtIds: <String>['a', 'b'],
            size: 120,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 8));
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.byKey(const ValueKey<String>('a')),
        reduce ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('b')),
        reduce ? findsNothing : findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('modal sheet is laid out in one frame only when reduced '
        '(reduce=$reduce)', (tester) async {
      _reduceMotion(tester, on: reduce);
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showNavisModalSheet<void>(
                context: context,
                builder: (_) => const SizedBox(
                  height: 200,
                  child: Center(child: Text('Sheet body')),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
      final bottom = tester.getBottomLeft(find.text('Sheet body')).dy;
      final viewportHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      // Animated: the sheet is still below the viewport after one frame.
      expect(bottom <= viewportHeight, reduce);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
