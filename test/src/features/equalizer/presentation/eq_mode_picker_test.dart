import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

// The editor's mode picker, measured with the bundled Inter (flutter_test's
// Ahem is far too wide). A separate file: loading a font is global to the
// test process, and the golden tests elsewhere must keep rendering in Ahem.
void main() {
  setUpAll(() async {
    await (FontLoader(
      navisFontFamily,
    )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load();
  });

  Future<ProviderContainer> mountEditor(
    WidgetTester tester, {
    required EqMode mode,
    required Size size,
    required double scale,
    bool saved = false,
  }) async {
    final container = await mount(
      tester,
      size: size,
      scale: scale,
      theme: buildLightTheme(Colors.indigo),
      configuration: EqConfiguration.flat(mode: mode),
      // A saved preset, open and clean: an edit then offers "Save Changes".
      setup: saved
          ? (c) => c.read(equalizerProvider.notifier).saveAs('Mine')
          : null,
    );
    final controller = container.read(equalizerProvider.notifier);
    await controller.discardChanges();
    if (mode != EqMode.simple) await controller.changeMode(mode);
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> edit(WidgetTester tester) async {
    final track = find.byKey(const ValueKey('eq-fader-track-2'));
    final height = tester.getSize(track).height;
    final gesture = await tester.startGesture(tester.getCenter(track));
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(Offset(0, -height / 12));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  final picker = find.byKey(const ValueKey('eq-mode-selector'));

  // 392-412 dp phones with the labelled Save Changes button were the worst
  // case: "Simple · 5 Bands" shrank to 0.55x (7.7 sp).
  for (final (size, scale) in const [
    (Size(320, 720), 1.0),
    (Size(360, 800), 1.0),
    (Size(390, 844), 1.0),
    (Size(412, 915), 1.0),
    (Size(320, 720), 2.0),
    (Size(390, 844), 2.0),
  ]) {
    for (final (mode, edited) in const [
      (EqMode.simple, true),
      (EqMode.simple, false),
      (EqMode.importedFixed, false),
    ]) {
      testWidgets(
        'mode picker stays legible: ${mode.name}${edited ? ' edited' : ''} '
        'at ${size.width.toInt()} @$scale',
        (tester) async {
          await mountEditor(
            tester,
            mode: mode,
            size: size,
            scale: scale,
            saved: edited,
          );
          if (edited) await edit(tester);
          final label = find.descendant(
            of: find.descendant(of: picker, matching: find.byType(Text)),
            matching: find.byType(RichText),
          );
          expect(label, findsOneWidget);
          final p = tester.renderObject<RenderParagraph>(label);
          // A FittedBox paints its child scaled down: its box over the text.
          final fitted = find.descendant(
            of: picker,
            matching: find.byType(FittedBox),
          );
          final drawn = fitted.evaluate().isEmpty
              ? 1.0
              : tester.getSize(fitted).width / p.size.width;
          final sp = p.textScaler.scale(p.text.style!.fontSize ?? 14) * drawn;
          expect(drawn, greaterThanOrEqualTo(.85), reason: 'scale $drawn');
          expect(sp, greaterThanOrEqualTo(12), reason: 'size $sp sp');
          expect(p.didExceedMaxLines, isFalse);
          // On screen, inside the window.
          final box = tester.getRect(picker);
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(size.width));
          expect(tester.takeException(), isNull);
        },
        skip: !sqliteAvailable,
      );
    }
  }

  testWidgets('large text splits the top bar without overflow', (tester) async {
    await mountEditor(
      tester,
      mode: EqMode.simple,
      size: const Size(390, 844),
      scale: 2,
    );
    final close = tester.getRect(find.byKey(const ValueKey('eq-editor-close')));
    final mode = tester.getRect(picker);
    expect(mode.top, greaterThanOrEqualTo(close.bottom - 1));
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('text 2.0 at 320 wide does not overflow', (tester) async {
    for (final mode in [EqMode.simple, EqMode.tenBand]) {
      await mountEditor(
        tester,
        mode: mode,
        size: const Size(320, 720),
        scale: 2,
      );
      expect(tester.takeException(), isNull);
    }
  }, skip: !sqliteAvailable);
}
