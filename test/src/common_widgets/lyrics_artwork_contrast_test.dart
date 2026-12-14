import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_background.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/theme/caption_tint.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// LY2: lyric ink keeps its contrast over the veiled Artwork cover, built the
/// way `NowPlayingBackdrop` wires it (scope accent + backdrop).
const _covers = <String, Color>{
  'near white': Color(0xFFFAFAFA),
  'pale yellow': Color(0xFFFFF59D),
  'pale cream': Color(0xFFFFF8E1),
  'dark teal': Color(0xFF0B2A26),
};

LyricsList _lyrics() => LyricsList(
  structuredLyrics: [
    StructuredLyrics(
      synced: true,
      line: [
        for (var i = 0; i < 5; i++)
          LyricLine(start: i * 1000, value: 'Line $i'),
      ],
    ),
  ],
);

Color _inkOf(WidgetTester tester, String text) {
  final style = tester
      .widget<AnimatedDefaultTextStyle>(
        find
            .ancestor(
              of: find.text(text),
              matching: find.byType(AnimatedDefaultTextStyle),
            )
            .first,
      )
      .style;
  return style.color!;
}

void main() {
  for (final dark in [false, true]) {
    for (final stage in [false, true]) {
      for (final adapted in [false, true]) {
        _covers.forEach((name, cover) {
          testWidgets(
            '${dark ? 'dark' : 'light'} ${stage ? 'stage' : 'inline'} '
            '${adapted ? 'adapted accent' : 'raw primary'} '
            'over $name keeps lyric contrast',
            (tester) async {
              // Dynamic colours on: the scheme is seeded from the cover.
              final scheme = ColorScheme.fromSeed(
                seedColor: cover,
                brightness: dark ? Brightness.dark : Brightness.light,
              );
              final style = NavisColorStyleData(
                style: NavisColorStyle.neutral,
                dark: dark,
                oled: false,
              );
              final backdrop = nowPlayingArtworkBackdrop(
                colorStyle: style,
                surface: scheme.surface,
                onSurface: scheme.onSurface,
                accent: scheme.primary,
                onSurfaceVariant: scheme.onSurfaceVariant,
                average: cover,
              );
              await tester.pumpWidget(
                MaterialApp(
                  theme: ThemeData(colorScheme: scheme),
                  home: Scaffold(
                    body: NowPlayingArtworkLayerScope(
                      active: true,
                      backdrop: backdrop,
                      accent: adapted
                          ? nowPlayingArtworkAccent(
                              colorStyle: style,
                              surface: scheme.surface,
                              onSurface: scheme.onSurface,
                              accent: scheme.primary,
                              average: cover,
                            )
                          : null,
                      child: LyricsDisplayWidget(
                        lyrics: _lyrics(),
                        currentPosition: const Duration(seconds: 2),
                        stageStyle: stage
                            ? const LyricsStageStyle(
                                currentSize: 32,
                                currentHeight: 40,
                                lineSize: 24,
                                lineHeight: 32,
                                gap: 8,
                                maxWidth: 600,
                                followAlignment: 0.4,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              // Line 2 is active; 0 is past, 4 is far in the future.
              expect(
                captionContrast(_inkOf(tester, 'Line 2'), backdrop),
                greaterThanOrEqualTo(4.5),
                reason: 'active line',
              );
              for (final line in ['Line 0', 'Line 1', 'Line 3', 'Line 4']) {
                expect(
                  captionContrast(_inkOf(tester, line), backdrop),
                  greaterThanOrEqualTo(3.0),
                  reason: line,
                );
              }
            },
          );
        });
      }
    }
  }

  testWidgets('without the Artwork scope the ink is the theme look', (
    tester,
  ) async {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.teal);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme),
        home: Scaffold(
          body: LyricsDisplayWidget(
            lyrics: _lyrics(),
            currentPosition: const Duration(seconds: 2),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_inkOf(tester, 'Line 2'), scheme.primary);
    expect(_inkOf(tester, 'Line 0'), scheme.onSurface.withValues(alpha: 0.5));
  });

  testWidgets('plain lyrics and footer keep contrast over the cover', (
    tester,
  ) async {
    const cover = Color(0xFFFFF59D);
    final scheme = ColorScheme.fromSeed(
      seedColor: cover,
      brightness: Brightness.dark,
    );
    final style = NavisColorStyleData(
      style: NavisColorStyle.neutral,
      dark: true,
      oled: false,
    );
    final backdrop = nowPlayingArtworkBackdrop(
      colorStyle: style,
      surface: scheme.surface,
      onSurface: scheme.onSurface,
      accent: scheme.primary,
      onSurfaceVariant: scheme.onSurfaceVariant,
      average: cover,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme),
        home: Scaffold(
          body: NowPlayingArtworkLayerScope(
            active: true,
            backdrop: backdrop,
            child: LyricsDisplayWidget(
              lyrics: LyricsList(value: 'plain words'),
              currentPosition: Duration.zero,
              sourceLabel: 'Source label',
              attribution: 'Attribution line',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Color colorOf(String text) =>
        tester.widget<Text>(find.textContaining(text)).style!.color!;
    expect(captionContrast(colorOf('plain words'), backdrop), greaterThan(4.5));
    expect(captionContrast(colorOf('Source label'), backdrop), greaterThan(3));
    expect(
      captionContrast(colorOf('Attribution line'), backdrop),
      greaterThan(3),
    );
  });

  testWidgets('empty state icon and text keep contrast over a pale cover', (
    tester,
  ) async {
    const cover = Color(0xFFFFF59D);
    final scheme = ColorScheme.fromSeed(
      seedColor: cover,
      brightness: Brightness.dark,
    );
    final style = NavisColorStyleData(
      style: NavisColorStyle.neutral,
      dark: true,
      oled: false,
    );
    final backdrop = nowPlayingArtworkBackdrop(
      colorStyle: style,
      surface: scheme.surface,
      onSurface: scheme.onSurface,
      accent: scheme.primary,
      onSurfaceVariant: scheme.onSurfaceVariant,
      average: cover,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: NowPlayingArtworkLayerScope(
            active: true,
            backdrop: backdrop,
            child: LyricsDisplayWidget(
              lyrics: LyricsList(),
              currentPosition: Duration.zero,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.text('No Lyrics Available'));
    expect(captionContrast(text.style!.color!, backdrop), greaterThan(4.5));
    final icon = tester.widget<Icon>(find.byIcon(Icons.lyrics_outlined));
    expect(captionContrast(icon.color!, backdrop), greaterThan(3));
  });
}
