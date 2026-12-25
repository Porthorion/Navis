import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/player/presentation/now_playing_scrub_veil.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/providers/app_providers.dart'
    show appSettingsProvider, lyricsProvider, nowPlayingArtShapeProvider;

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

  testWidgets('a song change during the fade-out keeps the old song line, '
      'never flashes the new one (#1422)', (tester) async {
    final scrub = ValueNotifier<NowPlayingScrub?>((
      target: const Duration(seconds: 3),
    ));
    addTearDown(scrub.dispose);
    LyricsResolution lyric(String text) => LyricsResolution(
      source: LyricsSource.serverSynced,
      lyrics: LyricsList(
        structuredLyrics: [
          StructuredLyrics(
            synced: true,
            line: [LyricLine(start: 0, value: text)],
          ),
        ],
      ),
    );
    Widget app(String songId) => ProviderScope(
      overrides: [
        nowPlayingArtShapeProvider.overrideWithValue('square'),
        appSettingsProvider.overrideWithValue(
          AsyncData(AppSettingsModel.defaults()),
        ),
        lyricsProvider.overrideWith((ref, id) async => lyric('line of $id')),
      ],
      child: MaterialApp(
        home: SizedBox(
          width: 280,
          height: 280,
          child: Stack(
            children: [NowPlayingScrubVeil(scrub: scrub, songId: songId)],
          ),
        ),
      ),
    );
    await tester.pumpWidget(app('a'));
    await tester.pump();
    await tester.pump();
    expect(find.text('line of a'), findsOneWidget);
    // The drag ends (the veil fades out) and the song changes meanwhile.
    scrub.value = null;
    await tester.pumpWidget(app('b'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('line of b'), findsNothing);
    expect(find.text('line of a'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('line of b'), findsNothing);
  });
}
