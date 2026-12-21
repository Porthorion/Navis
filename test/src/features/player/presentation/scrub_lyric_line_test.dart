import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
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

  group('ScrubBubbleAnchor (#1422)', () {
    const width = 400.0;
    final tail = find.byKey(const ValueKey<String>('scrubLyricBubbleTail'));

    /// A slider across [width] with the bubble at [fraction] of its track.
    Future<void> pumpAnchor(
      WidgetTester tester, {
      required double fraction,
      LyricsResolution lyrics = _plain,
      bool alwaysShowTime = true,
      double? overlayRadius,
      TextDirection direction = TextDirection.ltr,
    }) async {
      await tester.binding.setSurfaceSize(const Size(width, 300));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ms = (fraction * 1000).round();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWithValue(
              AsyncData(AppSettingsModel.defaults()),
            ),
            lyricsProvider.overrideWith((ref, id) async => lyrics),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                Directionality(textDirection: direction, child: child!),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 4,
                    overlayShape: overlayRadius == null
                        ? null
                        : RoundSliderOverlayShape(overlayRadius: overlayRadius),
                  ),
                  child: ScrubBubbleAnchor(
                    songId: 's',
                    target: Duration(milliseconds: ms),
                    duration: const Duration(seconds: 1),
                    alwaysShowTime: alwaysShowTime,
                    child: SizedBox(
                      height: 48,
                      child: NavisSlider(
                        value: ms.toDouble(),
                        max: 1000,
                        onChanged: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    testWidgets('centres on the thumb with the default 24 dp inset', (
      tester,
    ) async {
      await pumpAnchor(tester, fraction: 0.25);
      // Track 24 .. 376: the thumb is at 24 + 0.25 * 352.
      expect(tester.getCenter(_bubble).dx, closeTo(112, 1.5));
      expect(tester.getCenter(tail).dx, closeTo(112, 1.5));
    });

    testWidgets('follows a slider theme with a 14 dp overlay', (tester) async {
      await pumpAnchor(tester, fraction: 0.25, overlayRadius: 14);
      expect(tester.getCenter(_bubble).dx, closeTo(107, 1.5));
    });

    testWidgets('in RTL the thumb runs from the right: 1 % is at the right '
        'end', (tester) async {
      await pumpAnchor(tester, fraction: 0.01, direction: TextDirection.rtl);
      final thumbX = width - 24 - 0.01 * (width - 48);
      // The tail sits on the thumb; the bubble (wider than a real one under
      // the test font) is clamped to the window but still spans the thumb.
      expect(tester.getCenter(tail).dx, closeTo(thumbX, 1.5));
      final rect = tester.getRect(_bubble);
      expect(rect.left, lessThan(thumbX));
      expect(rect.right, greaterThan(thumbX));
      expect(tester.getCenter(_bubble).dx, greaterThan(width / 2));
    });

    testWidgets('a child that is not a slider draws no bubble', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWithValue(
              AsyncData(AppSettingsModel.defaults()),
            ),
            lyricsProvider.overrideWith((ref, id) async => _plain),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ScrubBubbleAnchor(
                songId: 's',
                target: const Duration(milliseconds: 500),
                duration: const Duration(seconds: 1),
                alwaysShowTime: true,
                child: const SizedBox(
                  height: 48,
                  child: ColoredBox(color: Colors.red),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(_bubble, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('has a pointer tail on the thumb', (tester) async {
      await pumpAnchor(tester, fraction: 0.5);
      expect(tail, findsOneWidget);
      expect(tester.getCenter(tail).dx, closeTo(width / 2, 1.5));
      // The tail meets the bubble's bottom edge.
      expect(
        tester.getTopLeft(tail).dy,
        closeTo(tester.getBottomLeft(_bubble).dy, 1),
      );
    });

    testWidgets('the bubble hugs a short line and caps a long one', (
      tester,
    ) async {
      await pumpAnchor(
        tester,
        fraction: 0.5,
        lyrics: LyricsResolution(
          source: LyricsSource.serverSynced,
          lyrics: LyricsList(
            structuredLyrics: [
              StructuredLyrics(
                synced: true,
                line: [LyricLine(start: 0, value: 'short line')],
              ),
            ],
          ),
        ),
        alwaysShowTime: false,
      );
      expect(find.text('short line'), findsOneWidget);
      expect(tester.getSize(_bubble).width, lessThan(220));
    });
  });
}
