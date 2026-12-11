import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/status_card.dart';

Widget _host(StatusCard card) => MaterialApp(
  localizationsDelegates: navisLocalizationsDelegates,
  home: Scaffold(body: card),
);

void main() {
  const glyph = Icon(Icons.pause_circle_outline);

  testWidgets('no close button without onDismiss, one with it', (tester) async {
    await tester.pumpWidget(
      _host(const StatusCard(glyph: glyph, title: 'Paused')),
    );
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    var dismissed = 0;
    await tester.pumpWidget(
      _host(
        StatusCard(glyph: glyph, title: 'Paused', onDismiss: () => dismissed++),
      ),
    );
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(dismissed, 1);
  });

  testWidgets('a busy action shows a spinner and cannot be pressed', (
    tester,
  ) async {
    var pressed = 0;
    Widget card({required bool busy}) => _host(
      StatusCard(
        glyph: glyph,
        title: 'Offline',
        actionLabel: 'Retry',
        actionBusy: busy,
        onAction: () => pressed++,
      ),
    );
    await tester.pumpWidget(card(busy: false));
    await tester.tap(find.text('Retry'));
    expect(pressed, 1);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pumpWidget(card(busy: true));
    expect(find.text('Retry'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TextButton),
        matching: find.bySemanticsLabel('Retry'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(TextButton), warnIfMissed: false);
    expect(pressed, 1);
  });

  testWidgets('a long title wraps fully unless titleMaxLines caps it', (
    tester,
  ) async {
    const title =
        'The download folder is missing, so downloads wait until it is back '
        'or you pick another folder.';
    Widget card({int? maxLines}) =>
        _host(StatusCard(glyph: glyph, title: title, titleMaxLines: maxLines));
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(card());
    var paragraph = tester.renderObject<RenderParagraph>(find.text(title));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.size.height, greaterThan(40));

    await tester.pumpWidget(card(maxLines: 1));
    paragraph = tester.renderObject<RenderParagraph>(find.text(title));
    expect(paragraph.didExceedMaxLines, isTrue);
  });

  testWidgets('a footer renders under the title', (tester) async {
    await tester.pumpWidget(
      _host(
        const StatusCard(glyph: glyph, title: 'Folder', footer: Text('Extra')),
      ),
    );
    expect(
      tester.getTopLeft(find.text('Extra')).dy,
      greaterThan(tester.getTopLeft(find.text('Folder')).dy),
    );
  });
}
