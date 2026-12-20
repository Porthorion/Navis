import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/presentation/now_playing_scrub_veil.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/providers/app_providers.dart'
    show nowPlayingArtShapeProvider;

void main() {
  final time = find.byKey(const ValueKey<String>('nowPlayingScrubTime'));

  testWidgets('112 sp readout fits h:mm:ss in a narrow art at text scale 1.3', (
    tester,
  ) async {
    final scrub = ValueNotifier<NowPlayingScrub?>((
      target: const Duration(hours: 1, minutes: 23, seconds: 45),
    ));
    addTearDown(scrub.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [nowPlayingArtShapeProvider.overrideWithValue('square')],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Center(
            child: SizedBox(
              width: 280,
              height: 280,
              child: Stack(children: [NowPlayingScrubVeil(scrub: scrub)]),
            ),
          ),
        ),
      ),
    );
    expect(tester.widget<Text>(time).data, '1:23:45');
    expect(tester.widget<Text>(time).style?.fontSize, closeTo(112, 1));
    final shown = tester.getBottomRight(time).dx - tester.getTopLeft(time).dx;
    expect(shown, lessThanOrEqualTo(280));
    expect(shown, greaterThan(150), reason: 'scaled down, not collapsed');
    expect(tester.takeException(), isNull);
  });
}
