import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';

String _label(int i) => i == 1 ? 'Rate 1 star' : 'Rate $i stars';

Future<void> _pump(
  WidgetTester tester, {
  required int? rating,
  required ValueChanged<int> onChanged,
  bool compact = false,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Center(
        child: RatingWidget(
          rating: rating,
          compact: compact,
          onChanged: onChanged,
        ),
      ),
    ),
  ),
);

void _expectSelected(WidgetTester tester, int rating) {
  for (var i = 1; i <= 5; i++) {
    final node = tester.getSemantics(find.bySemanticsLabel(_label(i)));
    expect(node.flagsCollection.isButton, isTrue, reason: 'star $i');
    expect(
      node.flagsCollection.isSelected,
      i <= rating ? Tristate.isTrue : Tristate.isFalse,
      reason: 'star $i',
    );
    expect(
      node.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
      reason: 'star $i',
    );
  }
}

void main() {
  testWidgets('each star is a labelled button, selected up to the rating', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, rating: 3, onChanged: (_) {});
    _expectSelected(tester, 3);
    handle.dispose();
  });

  testWidgets('stars meet the 48 px tap target and label guidelines', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, rating: 2, onChanged: (_) {});
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('compact stars are still labelled and 48 px tall', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, rating: null, compact: true, onChanged: (_) {});
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    final rect = tester.getSemantics(find.bySemanticsLabel(_label(4))).rect;
    expect(rect.height, greaterThanOrEqualTo(48));
    expect(rect.width, greaterThanOrEqualTo(28));
    handle.dispose();
  });

  testWidgets('tapping a star sets it; tapping the current rating clears', (
    tester,
  ) async {
    final taps = <int>[];
    await _pump(tester, rating: 3, onChanged: taps.add);
    await tester.tap(find.bySemanticsLabel(_label(5)));
    await tester.tap(find.bySemanticsLabel(_label(3)));
    expect(taps, <int>[5, 0]);
  });

  Future<void> pumpPitch(WidgetTester tester, ValueChanged<int>? onChanged) =>
      tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: RatingWidget(
                rating: 2,
                starPitch: 43,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
      );

  testWidgets('starPitch packs the stars 43 dp apart with 48 dp hit areas', (
    tester,
  ) async {
    final taps = <int>[];
    await pumpPitch(tester, taps.add);
    final first = tester.getCenter(find.bySemanticsLabel(_label(1)));
    final second = tester.getCenter(find.bySemanticsLabel(_label(2)));
    expect(second.dx - first.dx, closeTo(43, 0.01));
    expect(
      tester.getSize(find.bySemanticsLabel(_label(1))).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.bySemanticsLabel(_label(4)));
    expect(taps, <int>[4]);
  });

  testWidgets('a null onChanged draws the stars read-only', (tester) async {
    await pumpPitch(tester, null);
    expect(find.byIcon(Icons.star), findsNWidgets(2));
    expect(find.bySemanticsLabel(_label(3)), findsNothing);
  });

  group('star bounce (S2b)', () {
    final bounce = find.byKey(const ValueKey<String>('ratingStarBounce'));

    Future<void> pumpRating(WidgetTester tester, {bool reduce = false}) =>
        tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Center(child: RatingWidget(rating: 2, onChanged: (_) {})),
              ),
            ),
          ),
        );

    testWidgets('no ticker or bounce widget until a star is tapped', (
      tester,
    ) async {
      await pumpRating(tester);
      expect(bounce, findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('only the tapped star scales, then settles at 1', (
      tester,
    ) async {
      await pumpRating(tester);
      await tester.tap(find.bySemanticsLabel(_label(4)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(bounce, findsOneWidget);
      expect(
        tester.widget<ScaleTransition>(bounce).scale.value,
        greaterThan(1),
      );
      expect(
        find.descendant(of: bounce, matching: find.byIcon(Icons.star_border)),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<ScaleTransition>(bounce).scale.value, 1);
    });

    testWidgets('reduced motion taps without a bounce', (tester) async {
      await pumpRating(tester, reduce: true);
      await tester.tap(find.bySemanticsLabel(_label(4)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(bounce, findsNothing);
    });
  });

  testWidgets('rating 0 and null select no star', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, rating: 0, onChanged: (_) {});
    _expectSelected(tester, 0);
    await _pump(tester, rating: null, onChanged: (_) {});
    _expectSelected(tester, 0);
    handle.dispose();
  });

  // The album detail rating dialog: an AlertDialog whose content is the
  // non-compact RatingWidget (232 px wide at 360 dp).
  for (final width in <double>[320, 360]) {
    for (final scale in <double>[1, 2]) {
      testWidgets('in a dialog at ${width.toInt()} dp, text x$scale, all stars '
          'fit', (tester) async {
        final handle = tester.ensureSemantics();
        tester.view.physicalSize = Size(width, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('Rating'),
                      content: RatingWidget(rating: 3, onChanged: (_) {}),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final dialog = tester.getRect(find.byType(AlertDialog));
        for (var i = 1; i <= 5; i++) {
          final star = tester.getRect(find.bySemanticsLabel(_label(i)));
          expect(dialog.contains(star.topLeft), isTrue, reason: 'star $i');
          expect(dialog.contains(star.bottomRight), isTrue, reason: 'star $i');
        }
        handle.dispose();
      });
    }
  }
}
