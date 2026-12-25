import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/presentation/home_shelves.dart';
import 'package:navis/src/theme/navis_theme.dart';

/// Real Inter metrics: the built-in tile labels never break inside a word.
void main() {
  setUpAll(() async {
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    await inter.load();
  });

  for (final width in <double>[360, 412]) {
    for (final scale in <double>[1, 1.3]) {
      testWidgets('built-in labels stay on one line, full size '
          '($width dp, scale $scale)', (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildLightTheme(const Color(0xff6750a4)),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              // Eight picks, as on Home, so the grid scrolls instead of
              // stretching the tiles.
              home: Scaffold(
                body: HomeQuickPicksGrid(
                  horizontalPadding: 16,
                  picks: <HomeQuickPick>[
                    for (var i = 0; i < 8; i++)
                      HomeQuickPick(
                        kind: HomeQuickPickKind.downloaded,
                        id: '$i',
                        title: '',
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        // The first tile's title (the icon is a RichText too).
        final label = find.descendant(
          of: find.byKey(const ValueKey<String>('homeQuickPick-downloaded-0')),
          matching: find.byType(RichText),
        );
        final paragraph = tester.renderObject<RenderParagraph>(label.last);
        expect(paragraph.text.toPlainText().length, greaterThan(5));
        expect(paragraph.didExceedMaxLines, isFalse);
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: paragraph.text.toPlainText().length,
          ),
        );
        expect(boxes.map((b) => b.top.round()).toSet(), hasLength(1));
        // Full size: the tile made room instead of shrinking the text.
        expect(
          tester.getRect(label.last).width,
          moreOrLessEquals(paragraph.size.width, epsilon: 0.5),
        );
      });
    }
  }
}
