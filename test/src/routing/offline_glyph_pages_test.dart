import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/settings/presentation/privacy_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/offline_glyph.dart';

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/now_playing_harness.dart';
import '../../helpers/offline_glyph_harness.dart';
import '../../helpers/test_theme.dart';

Widget _app(ProviderContainer container, Widget home) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) => OfflineGlyphScopeHost(child: child!),
        home: home,
      ),
    );

void main() {
  testWidgets('a plain AppBar page: the glyph moves nothing', (tester) async {
    setAdaptiveTestViewport(tester, const Size(412, 900));
    final container = ProviderContainer(overrides: offlineGlyphOverrides);
    addTearDown(container.dispose);
    await tester.pumpWidget(_app(container, const PrivacyScreen()));
    await tester.pumpAndSettle();
    await expectOfflineGlyphMovesNothing(
      tester,
      title: find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(Text),
      ),
    );
  });

  testWidgets('pushed pages and root-navigator routes see the glyph scope', (
    tester,
  ) async {
    final container = ProviderContainer(overrides: offlineGlyphOverrides);
    addTearDown(container.dispose);
    bool? pushed;
    bool? root;
    await tester.pumpWidget(
      _app(
        container,
        Builder(
          builder: (context) => TextButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (c) {
                    pushed = OfflineGlyphScope.maybeOf(c) != null;
                    return const SizedBox();
                  },
                ),
              );
              Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(
                  builder: (c) {
                    root = OfflineGlyphScope.maybeOf(c) != null;
                    return const SizedBox();
                  },
                ),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(pushed, isTrue);
    expect(root, isTrue);
  });

  testWidgets('without a scope the glyph is an empty 40 dp box', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: Align(child: OfflineGlyph())),
        ),
      ),
    );
    expect(find.byKey(OfflineGlyph.glyphKey), findsNothing);
    expect(
      tester.getSize(find.byType(OfflineGlyph)),
      const Size.square(OfflineGlyph.reserve),
    );
  });

  group('Now Playing phone top bar', () {
    const song = PlaybackSnapshot(
      queueSongIds: <String>['song-1'],
      currentSongId: 'song-1',
      currentIndex: 0,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration(seconds: 42),
      duration: Duration(minutes: 3, seconds: 30),
      bufferedPosition: Duration(minutes: 1),
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    const actionKey = ValueKey<String>('npTestAction');

    Future<ProviderContainer> pump(
      WidgetTester tester, {
      required List<Widget> trailing,
    }) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = createNowPlayingContainer(
        overrides: [
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          ...offlineGlyphOverrides,
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state = song;
      await tester.pumpWidget(
        _app(
          container,
          Scaffold(body: NowPlayingScreen(topBarTrailing: trailing)),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('the 56 dp bar reserves the glyph; title and actions stay', (
      tester,
    ) async {
      await pump(
        tester,
        trailing: const <Widget>[Icon(Icons.more_vert, key: actionKey)],
      );
      await expectOfflineGlyphMovesNothing(
        tester,
        title: find.text('Midnight Drive'),
        action: find.byKey(actionKey),
      );
    });

    testWidgets('the bare 18 dp bar has no glyph slot', (tester) async {
      await pump(tester, trailing: const <Widget>[]);
      expect(find.byType(OfflineGlyph), findsNothing);
    });
  });
}
