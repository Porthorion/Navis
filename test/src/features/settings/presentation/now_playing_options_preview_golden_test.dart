import 'dart:io';

import 'package:flutter/services.dart' show ByteData, FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

/// #1405 phase B: the Now Playing stage in the pinned preview band, one cell
/// per look of the waveform, title alignment, full cover, card effect and
/// status bar settings (Modern layout). Fonts are loaded and shadows drawn like
/// the phone bottom golden.
const _cells =
    <
      ({
        String name,
        String off,
        String style,
        bool handle,
        String title,
        bool cover,
        NowPlayingCardEffect effect,
        bool push,
      })
    >[
      (
        name: 'bars',
        off: 'always',
        style: 'bars',
        handle: false,
        title: 'center',
        cover: false,
        effect: NowPlayingCardEffect.shadow,
        push: false,
      ),
      (
        name: 'mirrored-handle',
        off: 'always',
        style: 'mirrored',
        handle: true,
        title: 'center',
        cover: false,
        effect: NowPlayingCardEffect.shadow,
        push: false,
      ),
      (
        name: 'smooth-handle-start',
        off: 'always',
        style: 'smooth',
        handle: true,
        title: 'start',
        cover: false,
        effect: NowPlayingCardEffect.shadow,
        push: false,
      ),
      (
        name: 'waveform-off',
        off: 'off',
        style: 'bars',
        handle: false,
        title: 'center',
        cover: false,
        effect: NowPlayingCardEffect.shadow,
        push: false,
      ),
      (
        name: 'full-cover-shadow',
        off: 'always',
        style: 'bars',
        handle: false,
        title: 'center',
        cover: true,
        effect: NowPlayingCardEffect.shadow,
        push: false,
      ),
      (
        name: 'full-cover-glow',
        off: 'always',
        style: 'bars',
        handle: false,
        title: 'center',
        cover: true,
        effect: NowPlayingCardEffect.glow,
        push: false,
      ),
      (
        name: 'push-down',
        off: 'always',
        style: 'bars',
        handle: false,
        title: 'start',
        cover: false,
        effect: NowPlayingCardEffect.shadow,
        push: true,
      ),
      (
        name: 'push-down-full-cover-glow-mirrored',
        off: 'always',
        style: 'mirrored',
        handle: true,
        title: 'center',
        cover: true,
        effect: NowPlayingCardEffect.glow,
        push: true,
      ),
    ];

void main() {
  late NavisDatabase database;
  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> pumpGrid(WidgetTester tester, ThemeData theme) async {
    await tester.runAsync(() async {
      await (FontLoader(
        navisFontFamily,
      )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load();
      final icons = File(
        '${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (icons.existsSync()) {
        final bytes = await icons.readAsBytes();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    });
    setAdaptiveTestViewport(tester, const Size(1500, 416));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: testTheme(theme),
        home: Scaffold(
          body: Wrap(
            key: const ValueKey<String>('grid'),
            children: <Widget>[
              for (final c in _cells)
                ProviderScope(
                  overrides: [
                    ...withTestDatabase(database),
                    appSettingsProvider.overrideWithValue(
                      AsyncData(
                        const AppSettingsModel.defaults().copyWith(
                          nowPlayingLayout: 'coverFirst',
                          waveformSeekBar: c.off,
                          waveformStyle: c.style,
                          waveformShowHandle: c.handle,
                          nowPlayingTitleAlign: c.title,
                          nowPlayingFullCover: c.cover,
                          nowPlayingCardEffect: c.effect,
                          nowPlayingPushStatusBar: c.push,
                        ),
                      ),
                    ),
                  ],
                  child: Container(
                    width: 358,
                    height: kSectionPreviewBandHeight,
                    margin: const EdgeInsets.all(8),
                    color: theme.colorScheme.surfaceContainerLow,
                    // The stage reads the viewport: a phone.
                    child: Builder(
                      builder: (context) => MediaQuery(
                        data: MediaQuery.of(context)
                            .copyWith(size: const Size(390, 844)),
                        child: const NowPlayingLayoutPreviewStage(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  // Draw the real blurred shadow, not the harness's solid stand-in.
  Future<void> golden(WidgetTester tester, ThemeData theme, String file) async {
    debugDisableShadows = false;
    try {
      await pumpGrid(tester, theme);
      await expectLater(
        find.byKey(const ValueKey<String>('grid')),
        matchesGoldenFile('goldens/$file'),
      );
    } finally {
      debugDisableShadows = true;
    }
  }

  testWidgets('now playing options, light', (tester) async {
    await golden(
      tester,
      buildLightTheme(defaultColorSchemeSeedColor),
      'appearance_now_playing_options_light.png',
    );
  });

  testWidgets('now playing options, dark', (tester) async {
    await golden(
      tester,
      buildDarkTheme(defaultColorSchemeSeedColor),
      'appearance_now_playing_options_dark.png',
    );
  });
}
