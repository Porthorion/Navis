import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  bool compact = false,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
  bool withSecondary = true,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: EntityActionBar(
            quiet: true,
            compact: compact,
            onPlay: () {},
            onShuffle: () {},
            playKey: const ValueKey('play'),
            shuffleKey: const ValueKey('shuffle'),
            secondary: <Widget>[
              if (withSecondary)
                EntitySecondaryAction(
                  quiet: true,
                  compact: compact,
                  icon: const Icon(Icons.download_outlined),
                  label: 'Download',
                  onPressed: () {},
                ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('quiet Shuffle has no fill or side; secondary is a TextButton', (
    tester,
  ) async {
    await _pump(tester, width: 390);
    expect(find.byType(FilledButton), findsOneWidget); // Play only
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('shuffle')),
        matching: find.byType(Material),
      ),
      findsWidgets,
    );
    final shuffle = tester.widget<TextButton>(
      find.byKey(const ValueKey('shuffle')),
    );
    expect(shuffle.style?.backgroundColor, isNull);
    expect(shuffle.style?.side, isNull);
    expect(find.widgetWithText(TextButton, 'Download'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('compact quiet Shuffle and secondary are plain icon buttons', (
    tester,
  ) async {
    await _pump(tester, width: 390, compact: true);
    expect(find.byType(IconButton), findsNWidgets(3));
    expect(find.byTooltip('Shuffle'), findsOneWidget);
    expect(find.byKey(const ValueKey('shuffle')), findsOneWidget);
  });

  testWidgets('secondary group ends at the row end at 390', (tester) async {
    await _pump(tester, width: 390, compact: true);
    final end = tester.getTopRight(find.byTooltip('Download'));
    expect(end.dx, closeTo(390 - 16, 4.5)); // 48 px target around a 40 px icon
    final start = tester.getTopLeft(find.byKey(const ValueKey('play')));
    expect(start.dx, closeTo(16, 0.5));
  });

  testWidgets('RTL mirrors the spread', (tester) async {
    await _pump(
      tester,
      width: 390,
      compact: true,
      direction: TextDirection.rtl,
    );
    expect(tester.getTopLeft(find.byTooltip('Download')).dx, closeTo(16, 4.5));
    expect(
      tester.getTopRight(find.byKey(const ValueKey('play'))).dx,
      closeTo(390 - 16, 0.5),
    );
  });

  testWidgets('wraps at text scale 2.0 and 320 wide without overflow', (
    tester,
  ) async {
    await _pump(tester, width: 320, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(TextButton, 'Download'), findsOneWidget);
  });

  testWidgets('no secondary: bar shrinks to its content', (tester) async {
    await _pump(tester, width: 390, withSecondary: false);
    expect(tester.takeException(), isNull);
  });
}
