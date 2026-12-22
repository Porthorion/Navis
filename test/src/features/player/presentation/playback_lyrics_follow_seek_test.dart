import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/playback_lyrics_content.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

/// 60 synced lines, one a second: "line n" starts at n seconds.
final _synced = LyricsResolution(
  source: LyricsSource.serverSynced,
  lyrics: LyricsList(
    structuredLyrics: [
      StructuredLyrics(
        synced: true,
        line: [
          for (var i = 1; i <= 60; i++)
            LyricLine(start: i * 1000, value: 'line $i'),
        ],
      ),
    ],
  ),
);

Duration _s(int seconds) => Duration(seconds: seconds);

class _Rig {
  final scrub = ValueNotifier<NowPlayingScrub?>(null);
  final position = StreamController<Duration>.broadcast();
  final snapshot = StreamController<PlaybackSnapshot>.broadcast();

  void drag(int seconds) => scrub.value = (target: _s(seconds));
  void release() => scrub.value = null;
  void pending(int? seconds) => snapshot.add(
    const PlaybackSnapshot.idle().copyWith(
      pendingSeekPosition: seconds == null ? null : _s(seconds),
    ),
  );
}

Future<_Rig> _pump(
  WidgetTester tester, {
  LyricsResolution? lyrics,
  String songId = 'a',
  bool canSeek = true,
  _Rig? rig,
  bool reduceMotion = false,
  bool follow = true,
}) async {
  final r = rig ?? _Rig();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsProvider.overrideWithValue(
          AsyncData(
            AppSettingsModel.defaults().copyWith(lyricFollowSeeking: follow),
          ),
        ),
        lyricsProvider.overrideWith((ref, id) async => lyrics ?? _synced),
        playbackPositionProvider.overrideWith((ref) => r.position.stream),
        playbackSnapshotProvider.overrideWith((ref) => r.snapshot.stream),
        castFeatureUnavailableProvider.overrideWith((ref, feature) => !canSeek),
        audioHandlerProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 400,
            child: PlaybackLyricsContent(
              songId: songId,
              scrub: r.scrub as ValueListenable<NowPlayingScrub?>,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (rig == null) {
    r.position.add(_s(5));
    await tester.pumpAndSettle();
  }
  return r;
}

/// The start of the line shown as active, in seconds.
int _active(WidgetTester tester) => tester
    .widget<LyricsDisplayWidget>(find.byType(LyricsDisplayWidget))
    .currentPosition
    .inSeconds;

bool _onScreen(WidgetTester tester, String line) {
  final finder = find.text(line);
  if (finder.evaluate().isEmpty) return false;
  return tester
      .getRect(find.byType(LyricsDisplayWidget))
      .contains(tester.getCenter(finder.first));
}

void main() {
  testWidgets('a drag moves the active line to an unbuilt one', (tester) async {
    final rig = await _pump(tester);
    expect(_active(tester), 5);
    rig.drag(45);
    await tester.pump();
    await tester.pump();
    expect(_active(tester), 45);
    expect(_onScreen(tester, 'line 45'), isTrue);
    rig.position.add(_s(6));
    await tester.pump();
    expect(_active(tester), 45, reason: 'playback does not move a drag');
    // Back before the first line: the list goes to the top.
    rig.drag(0);
    await tester.pump();
    await tester.pump();
    expect(_onScreen(tester, 'line 1'), isTrue);
  });

  testWidgets('release does not flick back while the seek is in flight', (
    tester,
  ) async {
    final rig = await _pump(tester);
    rig.drag(45);
    await tester.pump();
    rig
      ..release()
      ..pending(45);
    await tester.pump();
    expect(_active(tester), 45);
    // A slow seek: well past the cap, old positions still arriving.
    rig.position.add(_s(6));
    await tester.pump(_s(3));
    expect(_active(tester), 45);
    rig.pending(null);
    await tester.pump();
    rig.position.add(_s(7)); // one more stale tick
    await tester.pump();
    expect(_active(tester), 45);
    rig.position.add(_s(45));
    await tester.pumpAndSettle();
    expect(_active(tester), 45);
    rig.position.add(_s(46));
    await tester.pumpAndSettle();
    expect(_active(tester), 46, reason: 'normal following is back');
  });

  testWidgets('after a short cap the next position wins', (tester) async {
    final rig = await _pump(tester);
    rig.drag(45);
    await tester.pump();
    rig
      ..release()
      ..pending(45);
    await tester.pump();
    rig.pending(null);
    await tester.pump();
    // Paused, or a slow cast receiver: no position, no flick back.
    await tester.pump(_s(3));
    expect(_active(tester), 45);
    // The seek did not land: playback takes over again.
    rig.position.add(_s(6));
    await tester.pumpAndSettle();
    expect(_active(tester), 6);
  });

  testWidgets('a receiver that cannot seek leaves the lyrics on playback', (
    tester,
  ) async {
    // The slider is disabled there, so no drag is ever published.
    final rig = await _pump(tester, canSeek: false);
    expect(_active(tester), 5);
    rig.position.add(_s(6));
    await tester.pumpAndSettle();
    expect(_active(tester), 6);
  });

  testWidgets('releasing on the target of a seek in flight still ends', (
    tester,
  ) async {
    final rig = await _pump(tester);
    rig.pending(45);
    await tester.pump();
    rig.drag(45);
    await tester.pump();
    rig.release();
    await tester.pump();
    await tester.pump();
    expect(_active(tester), 45);
    rig.pending(null);
    await tester.pump(_s(2));
    rig.position.add(_s(6));
    await tester.pumpAndSettle();
    expect(_active(tester), 6);
  });

  testWidgets('a drag without a seek returns to playback at once', (
    tester,
  ) async {
    final rig = await _pump(tester);
    rig.drag(45);
    await tester.pump();
    rig.release();
    await tester.pump();
    await tester.pump();
    expect(_active(tester), 5);
    await tester.pumpAndSettle();
    expect(_onScreen(tester, 'line 5'), isTrue);
  });

  testWidgets('a drag overrides a manual scroll hold and a pinch', (
    tester,
  ) async {
    final rig = await _pump(tester);
    await tester.drag(find.byType(LyricsDisplayWidget), const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(FloatingActionButton), findsOneWidget);
    // Same line as playback: the list still comes back to it.
    rig.drag(5);
    await tester.pump();
    await tester.pump();
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(_onScreen(tester, 'line 5'), isTrue);

    final pinch = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    final centre = tester.getCenter(find.byType(LyricsDisplayWidget));
    await pinch.panZoomStart(centre);
    await pinch.panZoomUpdate(centre, pan: const Offset(0, -20));
    rig.drag(30);
    await tester.pump();
    await tester.pump();
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(_onScreen(tester, 'line 30'), isTrue);
    await pinch.panZoomEnd();
    // Following resumes, and a later manual hold still times out.
    rig.release();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(LyricsDisplayWidget), const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await tester.pump(_s(3));
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('with the setting off a drag changes nothing', (tester) async {
    final rig = await _pump(tester, follow: false);
    rig.drag(45);
    await tester.pumpAndSettle();
    expect(_active(tester), 5);
    rig
      ..release()
      ..pending(45);
    await tester.pumpAndSettle();
    expect(_active(tester), 5);
  });

  testWidgets('reduce motion jumps during and after a drag', (tester) async {
    final rig = await _pump(tester, reduceMotion: true);
    rig.drag(45);
    await tester.pump();
    await tester.pump();
    expect(_onScreen(tester, 'line 45'), isTrue);
  });

  testWidgets('a song change drops the hold', (tester) async {
    final rig = await _pump(tester);
    rig.drag(45);
    await tester.pump();
    rig
      ..release()
      ..pending(45);
    await tester.pump();
    await _pump(tester, rig: rig, songId: 'b');
    rig.position.add(_s(2));
    await tester.pumpAndSettle();
    expect(_active(tester), 2);
  });

  testWidgets('unsynced and instrumental lyrics ignore a drag', (tester) async {
    for (final lyrics in <LyricsResolution>[
      const LyricsResolution(
        source: LyricsSource.serverPlain,
        lyrics: LyricsList(value: 'just words'),
      ),
      const LyricsResolution(
        source: LyricsSource.lrclibPlain,
        lyrics: LyricsList(),
        instrumental: true,
      ),
    ]) {
      final rig = await _pump(tester, lyrics: lyrics);
      rig.drag(45);
      await tester.pumpAndSettle();
      rig.release();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
