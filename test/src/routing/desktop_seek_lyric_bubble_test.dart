import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';

import '../../helpers/test_theme.dart';
import 'app_shell_navigation_harness.dart';

/// The lyric bubble over the desktop player bar and mini player thumb
/// (#1422).
final _synced = LyricsList(
  structuredLyrics: [
    StructuredLyrics(
      synced: true,
      line: [LyricLine(start: 0, value: 'every ripple counting out')],
    ),
  ],
);
const _plain = LyricsList(value: 'plain words');

final _bubble = find.byKey(const ValueKey<String>('scrubLyricBubble'));
final _bar = find.byKey(const ValueKey<String>('desktopPlayerBar'));

Future<void> _pump(
  WidgetTester tester, {
  required LyricsList lyrics,
  required bool mini,
  bool enabled = true,
  SnRecordingLikePlaybackHandler? handler,
  ValueNotifier<PlaybackSnapshot>? playing,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = mini
      ? const Size(560, 360)
      : const Size(1280, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final controller = DesktopWindowController.fallback(desktopRuntime: true);
  if (mini) await controller.setMiniPlayerMode(true);
  final settings = AppSettingsModel.defaults().copyWith(
    lyricWhileSeeking: enabled,
  );
  final container = snCreateContainerWithDatabase(
    overrides: <Override>[
      ...snAuthenticatedShellOverrides(
        desktopRuntime: true,
        lyrics: lyrics,
        playing: playing,
      ),
      if (handler != null) audioHandlerProvider.overrideWithValue(handler),
      desktopWindowControllerProvider.overrideWith((ref) => controller),
      appSettingsProvider.overrideWithValue(AsyncData(settings)),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: testNavisApp),
  );
  await tester.pumpAndSettle();
}

Future<TestGesture> _drag(WidgetTester tester, String sliderKey) async {
  final slider = find.byKey(ValueKey<String>(sliderKey));
  final gesture = await tester.startGesture(tester.getCenter(slider));
  await gesture.moveBy(const Offset(40, 0));
  await tester.pump();
  await tester.pump();
  return gesture;
}

void main() {
  for (final (name, mini, sliderKey) in [
    ('player bar', false, 'desktopPlayerSeekSlider'),
    ('mini player', true, 'desktopMiniPlayerSeekSlider'),
  ]) {
    testWidgets('$name: a drag held over a song change does not seek', (
      tester,
    ) async {
      final handler = SnRecordingLikePlaybackHandler();
      final playing = ValueNotifier(snActivePlayback);
      addTearDown(playing.dispose);
      await _pump(
        tester,
        lyrics: _synced,
        mini: mini,
        handler: handler,
        playing: playing,
      );
      final gesture = await _drag(tester, sliderKey);
      playing.value = snActivePlayback.copyWith(
        currentSongId: 'song-2',
        currentIndex: 1,
      );
      await tester.pumpAndSettle();
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_bubble, findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(handler.seekCalls, 0);
      expect(handler.previews, isEmpty);

      final next = await _drag(tester, sliderKey);
      await next.up();
      await tester.pumpAndSettle();
      expect(handler.seekCalls, 1);
      expect(tester.takeException(), isNull);
    });
  }

  group('desktop player bar', () {
    testWidgets('dragging shows the time and the line over the thumb, '
        'and the bar keeps its height', (tester) async {
      await _pump(tester, lyrics: _synced, mini: false);
      final height = tester.getSize(_bar).height;
      expect(_bubble, findsNothing);
      final gesture = await _drag(tester, 'desktopPlayerSeekSlider');
      expect(_bubble, findsOneWidget);
      expect(
        find.descendant(
          of: _bubble,
          matching: find.text('every ripple counting out'),
        ),
        findsOneWidget,
      );
      expect(tester.getSize(_bar).height, height);
      expect(
        height,
        DesktopPlaybackProgress.playerHeight(tester.element(_bar)),
      );
      // Above the thumb, inside the window.
      final rect = tester.getRect(_bubble);
      final slider = tester.getRect(
        find.byKey(const ValueKey<String>('desktopPlayerSeekSlider')),
      );
      expect(rect.bottom, lessThanOrEqualTo(slider.top));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(1280));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final (name, lyrics, enabled) in [
      ('plain lyrics', _plain, true),
      ('the setting off', _synced, false),
    ]) {
      testWidgets('$name: no bubble, the bar is as today', (tester) async {
        await _pump(tester, lyrics: lyrics, mini: false, enabled: enabled);
        final gesture = await _drag(tester, 'desktopPlayerSeekSlider');
        expect(_bubble, findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();
      });
    }
  });

  group('desktop mini player', () {
    testWidgets('dragging shows the time and the line', (tester) async {
      await _pump(tester, lyrics: _synced, mini: true);
      final gesture = await _drag(tester, 'desktopMiniPlayerSeekSlider');
      expect(_bubble, findsOneWidget);
      expect(find.text('every ripple counting out'), findsOneWidget);
      expect(
        find.descendant(of: _bubble, matching: find.textContaining(':')),
        findsOneWidget,
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final (name, lyrics, enabled) in [
      ('plain lyrics', _plain, true),
      ('the setting off', _synced, false),
    ]) {
      testWidgets('$name: the bubble still shows the time (the mini player '
          'had no readout)', (tester) async {
        await _pump(tester, lyrics: lyrics, mini: true, enabled: enabled);
        final gesture = await _drag(tester, 'desktopMiniPlayerSeekSlider');
        expect(_bubble, findsOneWidget);
        expect(find.text('every ripple counting out'), findsNothing);
        expect(find.text('plain words'), findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();
      });
    }
  });
}
