import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/presentation/scrub_lyric_line.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

final _synced = LyricsResolution(
  source: LyricsSource.serverSynced,
  lyrics: LyricsList(
    structuredLyrics: [
      StructuredLyrics(
        synced: true,
        line: [
          LyricLine(start: 2000, value: 'first line'),
          LyricLine(start: 6000, value: ' '),
          LyricLine(start: 9000, value: 'last line'),
        ],
      ),
    ],
  ),
);

const _plain = LyricsResolution(
  source: LyricsSource.serverPlain,
  lyrics: LyricsList(value: 'just words'),
);

const _instrumental = LyricsResolution(
  source: LyricsSource.lrclibPlain,
  lyrics: LyricsList(),
  instrumental: true,
);

final _line = find.byKey(const ValueKey<String>('scrubLyricLine'));
final _gap = find.byKey(const ValueKey<String>('scrubLyricGap'));
final _bubble = find.byKey(const ValueKey<String>('scrubLyricBubble'));

Future<void> _pump(
  WidgetTester tester, {
  required Duration target,
  LyricsResolution? lyrics,
  bool enabled = true,
  bool reduceMotion = false,
  double textScale = 1,
  Widget Function(Duration)? build,
  bool loading = false,
  Object? error,
}) async {
  final overrides = <Override>[
    appSettingsProvider.overrideWithValue(
      AsyncData(
        AppSettingsModel.defaults().copyWith(lyricWhileSeeking: enabled),
      ),
    ),
    lyricsProvider.overrideWith((ref, id) async {
      if (error != null) throw error;
      if (loading) await Completer<void>().future;
      return lyrics!;
    }),
  ];
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 320,
              child: (build ?? (t) => ScrubLyricLine(songId: 's', target: t))(
                target,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  group('ScrubLyricLine', () {
    testWidgets('synced lyrics show the active line', (tester) async {
      await _pump(tester, target: const Duration(seconds: 3), lyrics: _synced);
      expect(find.text('first line'), findsOneWidget);
      expect(_gap, findsNothing);
    });

    testWidgets('a gap line and the intro show a dim music note', (
      tester,
    ) async {
      await _pump(tester, target: const Duration(seconds: 7), lyrics: _synced);
      expect(_gap, findsOneWidget);
      expect(find.text('\u266A'), findsOneWidget);
      await _pump(tester, target: const Duration(seconds: 1), lyrics: _synced);
      expect(_gap, findsOneWidget);
    });

    for (final (name, lyrics, enabled) in [
      ('plain lyrics', _plain, true),
      ('instrumental', _instrumental, true),
      ('the setting off', _synced, false),
    ]) {
      testWidgets('draws nothing for $name', (tester) async {
        await _pump(
          tester,
          target: const Duration(seconds: 3),
          lyrics: lyrics,
          enabled: enabled,
        );
        expect(_line, findsNothing);
        expect(_gap, findsNothing);
        expect(tester.getSize(find.byType(ScrubLyricLine)).height, 0);
      });
    }

    testWidgets('draws nothing while lyrics load or fail', (tester) async {
      await _pump(tester, target: const Duration(seconds: 3), loading: true);
      expect(_line, findsNothing);
      expect(tester.getSize(find.byType(ScrubLyricLine)).height, 0);
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        error: StateError('no lyrics'),
      );
      expect(_line, findsNothing);
      expect(tester.getSize(find.byType(ScrubLyricLine)).height, 0);
    });

    testWidgets('a long line clamps to two lines with an ellipsis', (
      tester,
    ) async {
      final long = LyricsResolution(
        source: LyricsSource.serverSynced,
        lyrics: LyricsList(
          structuredLyrics: [
            StructuredLyrics(
              synced: true,
              line: [
                LyricLine(
                  start: 0,
                  value: List.filled(40, 'lighthouse').join(' '),
                ),
              ],
            ),
          ],
        ),
      );
      await _pump(
        tester,
        target: const Duration(seconds: 1),
        lyrics: long,
        textScale: 1.3,
      );
      final text = tester.widget<Text>(_line);
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(text.style?.fontSize, 17 * 1.0);
      expect(text.style?.fontWeight, FontWeight.w600);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the height of two lines is reserved, short or long', (
      tester,
    ) async {
      await _pump(tester, target: const Duration(seconds: 3), lyrics: _synced);
      final short = tester.getSize(find.byType(ScrubLyricLine)).height;
      await _pump(tester, target: const Duration(seconds: 7), lyrics: _synced);
      expect(tester.getSize(find.byType(ScrubLyricLine)).height, short);
      expect(short, greaterThanOrEqualTo(2 * 17));
    });

    testWidgets('a new line cross-fades in 130 ms', (tester) async {
      await _pump(tester, target: const Duration(seconds: 3), lyrics: _synced);
      expect(find.text('first line'), findsOneWidget);
      // Same tree, new target: the old line is still there mid-fade.
      await _pump(tester, target: const Duration(seconds: 10), lyrics: _synced);
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('first line'), findsOneWidget);
      expect(find.text('last line'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('first line'), findsNothing);
      expect(find.text('last line'), findsOneWidget);
    });

    testWidgets('reduced motion swaps the line at once', (tester) async {
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        lyrics: _synced,
        reduceMotion: true,
      );
      await _pump(
        tester,
        target: const Duration(seconds: 10),
        lyrics: _synced,
        reduceMotion: true,
      );
      expect(find.text('first line'), findsNothing);
      expect(find.text('last line'), findsOneWidget);
    });
  });

  group('ScrubReadoutBubble', () {
    Widget bubble(Duration t, {bool alwaysShowTime = false}) =>
        ScrubReadoutBubble(
          songId: 's',
          target: t,
          alwaysShowTime: alwaysShowTime,
        );

    testWidgets('shows the time and the line', (tester) async {
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        lyrics: _synced,
        build: bubble,
      );
      expect(_bubble, findsOneWidget);
      expect(find.text('0:03'), findsOneWidget);
      expect(find.text('first line'), findsOneWidget);
    });

    testWidgets('no line: nothing, unless the time is always shown', (
      tester,
    ) async {
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        lyrics: _plain,
        build: bubble,
      );
      expect(_bubble, findsNothing);
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        lyrics: _plain,
        build: (t) => bubble(t, alwaysShowTime: true),
      );
      expect(_bubble, findsOneWidget);
      expect(find.text('0:03'), findsOneWidget);
      expect(_line, findsNothing);
    });

    testWidgets('setting off: only the always-on time bubble remains', (
      tester,
    ) async {
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        lyrics: _synced,
        enabled: false,
        build: bubble,
      );
      expect(_bubble, findsNothing);
      await _pump(
        tester,
        target: const Duration(seconds: 3),
        lyrics: _synced,
        enabled: false,
        build: (t) => bubble(t, alwaysShowTime: true),
      );
      expect(_bubble, findsOneWidget);
      expect(_line, findsNothing);
    });
  });
}
