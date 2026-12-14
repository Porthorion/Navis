import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_top_bar.dart';
import 'package:navis/src/features/equalizer/presentation/eq_fader_bank.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_editor.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_geometry.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/diagnostics_presentation_controller.dart';

import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

EqState _state(ProviderContainer c) => c.read(equalizerProvider).requireValue;

EqController _controller(ProviderContainer c) =>
    c.read(equalizerProvider.notifier);

double _gain(ProviderContainer c, int band) =>
    _state(c).configuration.filters[band].gainDb;

Finder _fader(int i) => find.byKey(ValueKey('eq-fader-$i'));

/// Mounts the editor on a clean flat preset in [mode], with no history.
Future<ProviderContainer> _mount(
  WidgetTester tester, {
  EqMode mode = EqMode.simple,
  Size size = const Size(390, 844),
  double scale = 1,
  bool desktop = false,
  Widget? home,
  Widget Function(Widget child)? wrap,
}) async {
  final container = await mount(
    tester,
    size: size,
    scale: scale,
    desktop: desktop,
    home: home,
    wrap: wrap,
    configuration: EqConfiguration.flat(mode: mode),
  );
  await _controller(container).discardChanges();
  if (mode != EqMode.simple) await _controller(container).changeMode(mode);
  await tester.pumpAndSettle();
  return container;
}

Future<void> _dragUp(
  WidgetTester tester,
  int band,
  double fraction, {
  bool release = true,
}) async {
  final track = find.byKey(ValueKey('eq-fader-track-$band'));
  final height = tester.getSize(track).height;
  final gesture = await tester.startGesture(tester.getCenter(track));
  for (var i = 0; i < 4; i++) {
    await gesture.moveBy(Offset(0, -height * fraction / 4));
    await tester.pump();
  }
  if (release) {
    await gesture.up();
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'Simple shows five labelled faders, zone groups, hint and strip',
    (tester) async {
      await _mount(tester);
      for (var i = 0; i < 5; i++) {
        expect(_fader(i), findsOneWidget);
      }
      for (final label in ['63', '250', '1k', '4k', '16k']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Drag up to boost, down to cut'), findsOneWidget);
      expect(find.byKey(const ValueKey('eq-fader-strip')), findsOneWidget);
      // The only graph is the read-only strip: no canvas, no band panel.
      final graphs = tester.widgetList<EqGraphEditor>(
        find.byType(EqGraphEditor),
      );
      expect(graphs.length, 1);
      expect(graphs.single.readOnly, isTrue);
      expect(find.byKey(const ValueKey('eq-band-panel')), findsNothing);
      // 250 sits under Bass, 4k under Treble.
      double centre(Finder f) => tester.getCenter(f).dx;
      final bass = centre(find.text('Bass'));
      expect(bass, closeTo((centre(_fader(0)) + centre(_fader(1))) / 2, 1));
      expect(centre(find.text('Mids')), closeTo(centre(_fader(2)), 1));
      expect(
        centre(find.text('Treble')),
        closeTo((centre(_fader(3)) + centre(_fader(4))) / 2, 1),
      );
    },
    skip: !sqliteAvailable,
  );

  testWidgets('a drag of a third of the track gives +8 dB as one undo entry', (
    tester,
  ) async {
    final container = await _mount(tester);
    await _dragUp(tester, 2, 1 / 3);
    expect(_gain(container, 2), closeTo(8, .2));
    expect(_controller(container).canUndo, isTrue);
    await _controller(container).undo();
    await tester.pumpAndSettle();
    expect(_gain(container, 2), 0);
    expect(_controller(container).canUndo, isFalse);
  }, skip: !sqliteAvailable);

  testWidgets(
    'touching a fader without moving selects it and changes nothing',
    (tester) async {
      final container = await _mount(tester);
      await tester.tap(_fader(3));
      await tester.pumpAndSettle();
      expect(_gain(container, 3), 0);
      expect(_controller(container).canUndo, isFalse);
      expect(find.text('Treble · 4 kHz'), findsOneWidget);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('a relative drag does not jump when the touch is off-centre', (
    tester,
  ) async {
    final container = await _mount(tester);
    final track = find.byKey(const ValueKey('eq-fader-track-1'));
    final top = tester.getTopLeft(track) + const Offset(10, 6);
    final gesture = await tester.startGesture(top);
    await tester.pump();
    expect(_gain(container, 1), 0);
    await gesture.moveBy(const Offset(0, -2));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_gain(container, 1).abs(), lessThan(2));
  }, skip: !sqliteAvailable);

  testWidgets('+ is one undo entry per press and stops at +24', (tester) async {
    final container = await _mount(tester);
    await tester.tap(_fader(0));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('eq-fader-plus')));
      await tester.pumpAndSettle();
    }
    expect(_gain(container, 0), 1.5);
    for (final expected in [1.0, .5, 0.0]) {
      await _controller(container).undo();
      await tester.pumpAndSettle();
      expect(_gain(container, 0), expected);
    }
    expect(_controller(container).canUndo, isFalse);
    await tester.tap(find.byKey(const ValueKey('eq-fader-minus')));
    await tester.pumpAndSettle();
    expect(_gain(container, 0), -.5);
    final config = _state(container).configuration;
    final filters = [...config.filters];
    filters[0] = filters[0].copyWith(gainDb: 24);
    await _controller(container)
        .setConfiguration(config.copyWith(filters: filters));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('eq-fader-plus')))
          .onPressed,
      isNull,
    );
  }, skip: !sqliteAvailable);

  testWidgets('the Gain pencil opens the number editor; Done and Cancel', (
    tester,
  ) async {
    final container = await _mount(tester);
    await tester.tap(_fader(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-fader-gain')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('eq-edit-gain')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('eq-edit-gain')), '4.5');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('eq-number-done')));
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 4.5);
    await tester.tap(find.byKey(const ValueKey('eq-fader-gain')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('eq-edit-gain')), '9');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('eq-number-cancel')));
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 4.5);
  }, skip: !sqliteAvailable);

  testWidgets('closing mid-drag persists the dragged value', (tester) async {
    final container = await _mount(tester);
    final track = find.byKey(const ValueKey('eq-fader-track-2'));
    final gesture = await tester.startGesture(tester.getCenter(track));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard Changes?'), findsOneWidget);
    final asked = _gain(container, 2);
    expect(asked, greaterThan(0));
    await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    final stored = (await container.read(eqRepositoryProvider).load())
        .configuration
        .filters[2]
        .gainDb;
    expect(stored, asked);
  }, skip: !sqliteAvailable);

  testWidgets('a fader edit survives Keep Draft and shows after reopening', (
    tester,
  ) async {
    final container = await mount(
      tester,
      configuration: EqConfiguration.flat(),
      home: const EqNoticeFrame(child: EqEditorScreen()),
    );
    await _controller(container).discardChanges();
    await tester.pumpAndSettle();
    await _dragUp(tester, 0, .25);
    final dragged = _gain(container, 0);
    expect(dragged, greaterThan(4));
    await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
    await tester.pumpAndSettle();
    expect(_gain(container, 0), dragged);
    expect(
      (await container.read(eqRepositoryProvider).load())
          .configuration
          .filters[0]
          .gainDb,
      dragged,
    );
  }, skip: !sqliteAvailable);

  testWidgets('Band On off dims the column and keeps the curve valid', (
    tester,
  ) async {
    final container = await _mount(tester);
    await tester.tap(_fader(2));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-band-enabled')));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.filters[2].enabled, isFalse);
    expect(_state(container).configuration.isValid, isTrue);
    final opacity = tester.widget<Opacity>(
      find.descendant(of: _fader(2), matching: find.byType(Opacity)),
    );
    expect(opacity.opacity, lessThan(1));
  }, skip: !sqliteAvailable);

  for (final mode in [EqMode.simple, EqMode.tenBand]) {
    testWidgets('the preamp row opens the preamp editor in ${mode.name}', (
      tester,
    ) async {
      await _mount(tester, mode: mode);
      await tester.tap(find.byKey(const ValueKey('eq-input-preamp')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('eq-edit-preamp')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('eq-number-cancel')));
      await tester.pumpAndSettle();
    }, skip: !sqliteAvailable);
  }

  testWidgets('Edit in Advanced switches to the graph canvas', (tester) async {
    final container = await _mount(tester);
    await tester.tap(find.byKey(const ValueKey('eq-edit-advanced')));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.mode, EqMode.advanced);
    expect(find.byKey(const ValueKey('eq-fader-bank')), findsNothing);
    expect(find.byKey(const ValueKey('eq-graph-plot')), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('keyboard: Up changes the gain, Right moves the selection', (
    tester,
  ) async {
    final container = await _mount(tester, size: const Size(1280, 900));
    await tester.tap(_fader(1));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 1.0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Mids · 1 kHz'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_gain(container, 2), -.5);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(_gain(container, 2), 0);
  }, skip: !sqliteAvailable);

  testWidgets('keyboard: a mouse press on a column takes focus from a button', (
    tester,
  ) async {
    final container = await _mount(
      tester,
      size: const Size(1280, 900),
      desktop: true,
      // The desktop shell's pointer boundary (app.dart) clears primary focus
      // on every pointer down, after the column's own listener has run.
      wrap: (child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        child: child,
      ),
    );
    // Another control owns primary focus first.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('eq-fader-1'));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('eq-fader-track-1'))),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'eq-fader-1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 1.0);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 0);
  }, skip: !sqliteAvailable);

  testWidgets('a fader is a slider for TalkBack with ±0.5 dB actions', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final container = await _mount(tester);
    final finder = find.bySemanticsLabel('Bass, 63 hertz');
    expect(finder, findsOneWidget);
    final node = tester.getSemantics(finder);
    final data = node.getSemanticsData();
    expect(data.flagsCollection.isSlider, isTrue);
    expect(data.value, '0.0 dB');
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    void perform(SemanticsAction action) => tester
        .binding
        .pipelineOwner
        .semanticsOwner!
        .performAction(tester.getSemantics(finder).id, action);
    perform(SemanticsAction.increase);
    await tester.pumpAndSettle();
    expect(_gain(container, 0), .5);
    expect(tester.getSemantics(finder).value, '+0.5 dB');
    perform(SemanticsAction.decrease);
    await tester.pumpAndSettle();
    expect(_gain(container, 0), 0);
    handle.dispose();
  }, skip: !sqliteAvailable);

  group('layouts', () {
    testWidgets('10 Bands at 320 wide: no overflow, full-column hit areas', (
      tester,
    ) async {
      await _mount(tester, mode: EqMode.tenBand, size: const Size(320, 720));
      expect(tester.takeException(), isNull);
      final bank = tester.getSize(find.byKey(const ValueKey('eq-fader-bank')));
      for (var i = 0; i < 10; i++) {
        expect(tester.getSize(_fader(i)).width, closeTo(bank.width / 10, .01));
      }
      expect(find.text('31'), findsOneWidget);
      expect(find.text('16k'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('text 2.0 at 320 wide does not overflow', (tester) async {
      for (final mode in [EqMode.simple, EqMode.tenBand]) {
        await _mount(tester, mode: mode, size: const Size(320, 720), scale: 2);
        expect(tester.takeException(), isNull);
      }
    }, skip: !sqliteAvailable);

    testWidgets(
      'mode picker, eyebrow and Band Enabled are laid out whole at 390 @2.0 and 320 @1.0',
      (tester) async {
        for (final (size, scale) in [
          (const Size(390, 844), 2.0),
          (const Size(320, 720), 1.0),
        ]) {
          for (final mode in [EqMode.simple, EqMode.tenBand]) {
            await _mount(tester, mode: mode, size: size, scale: scale);
            for (final scope in [
              find.byKey(const ValueKey('eq-mode-selector')),
              find.byKey(const ValueKey('eq-editor-eyebrow')),
              find.text('Band Enabled'),
            ]) {
              final texts = find.descendant(
                of: scope,
                matching: find.byType(RichText),
              );
              for (final e in texts.evaluate()) {
                final p = e.renderObject! as RenderParagraph;
                final plain = p.text.toPlainText();
                // The test font is a full em wide: the long eyebrow cannot fit
                // at 2.0 here, while the real font does.
                if (scale > 1 && plain.startsWith('Editing')) continue;
                expect(
                  p.didExceedMaxLines,
                  isFalse,
                  reason:
                      '"$plain" is cut at ${size.width} @$scale (${mode.name})',
                );
                // No word is broken across lines: the box is as wide as the
                // longest word.
                final widest = plain
                    .split(RegExp(r'\s+'))
                    .map((w) {
                      final tp = TextPainter(
                        text: TextSpan(text: w, style: p.text.style),
                        textDirection: TextDirection.ltr,
                        textScaler: p.textScaler,
                      )..layout();
                      return tp.width;
                    })
                    .fold<double>(0, (a, b) => a > b ? a : b);
                expect(
                  p.size.width + .5,
                  greaterThanOrEqualTo(widest),
                  reason: '"$plain" breaks a word at ${size.width} @$scale',
                );
              }
            }
          }
        }
      },
      skip: !sqliteAvailable,
    );

    testWidgets('the panel and the columns share one frequency format', (
      tester,
    ) async {
      await _mount(tester, size: const Size(1280, 900));
      await tester.tap(_fader(3));
      await tester.pumpAndSettle();
      expect(find.text('Treble · 4 kHz'), findsOneWidget);
      await tester.tap(_fader(0));
      await tester.pumpAndSettle();
      expect(find.text('Bass · 63 Hz'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('landscape and desktop sit side by side with a centred bank', (
      tester,
    ) async {
      for (final (size, desktop) in [
        (const Size(844, 390), false),
        (const Size(1280, 900), true),
      ]) {
        await _mount(
          tester,
          mode: EqMode.tenBand,
          size: size,
          desktop: desktop,
        );
        expect(tester.takeException(), isNull);
        final bank = tester.getRect(
          find.byKey(const ValueKey('eq-fader-bank')),
        );
        final panel = tester.getRect(
          find.byKey(const ValueKey('eq-fader-panel')),
        );
        expect(panel.left, greaterThanOrEqualTo(bank.right));
        if (size.width > 1000) {
          expect(bank.width, 720);
          final area = tester.getRect(
            find.byKey(const ValueKey('eq-fader-strip')),
          );
          expect(bank.center.dx, closeTo(area.center.dx, 1));
        }
      }
    }, skip: !sqliteAvailable);

    testWidgets('RTL keeps the bank left to right and mirrors the panel', (
      tester,
    ) async {
      await _mount(
        tester,
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: EqNoticeFrame(child: EqEditorScreen()),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getCenter(_fader(0)).dx,
        lessThan(tester.getCenter(_fader(1)).dx),
      );
      expect(
        tester.getCenter(find.byKey(const ValueKey('eq-fader-minus'))).dx,
        greaterThan(
          tester.getCenter(find.byKey(const ValueKey('eq-fader-plus'))).dx,
        ),
      );
    }, skip: !sqliteAvailable);
  });

  testWidgets(
    'diagnostics: dragBand and nudge work, profileGraph is unavailable',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('navis_eq_fader_test_');
      addTearDown(() => root.deleteSync(recursive: true));
      final diagnostics = DiagnosticsPresentationController(
        artifactRoot: root,
        frameWaiter: () => tester.pumpAndSettle(),
      );
      final container = await mountView(tester, wrap: diagnostics.wrap);
      await _controller(container).discardChanges();
      await tester.pumpAndSettle();
      await diagnostics.activateEqualizerControl(action: 'open');
      await diagnostics.activateEqualizerControl(
        action: 'dragBand',
        index: 1,
        dy: -40,
      );
      expect(_gain(container, 1), greaterThan(0));
      final before = _gain(container, 1);
      Object? bad;
      try {
        await diagnostics.activateEqualizerControl(
          action: 'nudge',
          value: 'sideways',
        );
      } on Object catch (e) {
        bad = e;
      }
      expect(bad, isA<FormatException>());
      await diagnostics.activateEqualizerControl(action: 'nudge', value: 'up');
      expect(_gain(container, 1), closeTo(before + .5, .001));
      await diagnostics.activateEqualizerControl(
        action: 'nudge',
        value: 'down',
      );
      expect(_gain(container, 1), closeTo(before, .001));
      Object? error;
      try {
        await diagnostics.activateEqualizerControl(
          action: 'profileGraph',
          index: 1,
        );
      } on Object catch (e) {
        error = e;
      }
      expect(error, isA<DiagnosticsPresentationUnavailable>());
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'diagnostics cancelDrag previews the drag, then restores it with no undo entry',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('navis_eq_fader_test_');
      addTearDown(() => root.deleteSync(recursive: true));
      final diagnostics = DiagnosticsPresentationController(
        artifactRoot: root,
        frameWaiter: () => tester.pumpAndSettle(),
      );
      final container = await mountView(tester, wrap: diagnostics.wrap);
      await _controller(container).discardChanges();
      await tester.pumpAndSettle();
      await diagnostics.activateEqualizerControl(action: 'open');
      final seen = <double>[];
      container.listen(
        equalizerProvider,
        (_, next) =>
            seen.add(next.requireValue.configuration.filters[1].gainDb),
      );
      await diagnostics.activateEqualizerControl(
        action: 'cancelDrag',
        index: 1,
        dy: -80,
      );
      // The drag really moved the curve (a preview was applied) ...
      expect(seen.any((gain) => gain > 1), isTrue);
      // ... and the cancel put it back without recording an Undo entry.
      expect(_gain(container, 1), 0);
      expect(_controller(container).canUndo, isFalse);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('a second finger never takes over a running drag', (
    tester,
  ) async {
    final container = await _mount(tester);
    final a = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('eq-fader-track-2'))),
      pointer: 1,
    );
    await a.moveBy(const Offset(0, -40));
    await tester.pump();
    final b = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('eq-fader-track-3'))),
      pointer: 2,
    );
    await b.moveBy(const Offset(0, -60));
    await tester.pump();
    await a.moveBy(const Offset(0, -40));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(_gain(container, 2), greaterThan(0));
    expect(_gain(container, 3), 0);
    await _controller(container).undo();
    await tester.pumpAndSettle();
    expect(_gain(container, 2), 0);
    expect(_controller(container).canUndo, isFalse);
  }, skip: !sqliteAvailable);

  testWidgets('a cancelled touch reverts the drag', (tester) async {
    final container = await _mount(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('eq-fader-track-1'))),
    );
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump();
    expect(_gain(container, 1), greaterThan(0));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 0);
    expect(_controller(container).canUndo, isFalse);
  }, skip: !sqliteAvailable);

  testWidgets('10 Bands with the keyboard up while typing does not overflow', (
    tester,
  ) async {
    await mount(
      tester,
      size: const Size(375, 667),
      keyboard: true,
      configuration: EqConfiguration.flat(mode: EqMode.tenBand),
    );
    final state = tester.state<EqEditorScreenState>(
      find.byType(EqEditorScreen),
    );
    state.editNumber('gain');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    unawaited(state.cancelNumber());
    await tester.pumpAndSettle();
  }, skip: !sqliteAvailable);

  testWidgets('a fader at the limit offers no further step', (tester) async {
    final handle = tester.ensureSemantics();
    final container = await _mount(tester);
    final config = _state(container).configuration;
    final filters = [...config.filters];
    filters[0] = filters[0].copyWith(gainDb: 24);
    await _controller(container)
        .setConfiguration(config.copyWith(filters: filters));
    await tester.pumpAndSettle();
    final data = tester
        .getSemantics(find.bySemanticsLabel('Bass, 63 hertz'))
        .getSemanticsData();
    expect(data.hasAction(SemanticsAction.increase), isFalse);
    expect(data.increasedValue, '+24.0 dB');
    handle.dispose();
  }, skip: !sqliteAvailable);

  group('a second finger', () {
    Future<TestGesture> hold(
      WidgetTester tester,
      int band, {
      required int pointer,
      double dy = -40,
    }) async {
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('eq-fader-track-$band'))),
        pointer: pointer,
      );
      await g.moveBy(Offset(0, dy));
      await tester.pump();
      return g;
    }

    for (final (name, tap) in [
      ('the Gain pencil', 'eq-fader-gain'),
      ('the preamp row', 'eq-input-preamp'),
    ]) {
      testWidgets('on $name mid-drag never leaves stored != shown', (
        tester,
      ) async {
        final container = await _mount(tester);
        final a = await hold(tester, 2, pointer: 1);
        await a.moveBy(const Offset(0, -30));
        await tester.pump();
        await tester.tap(find.byKey(ValueKey(tap)));
        await tester.pump();
        await a.moveBy(const Offset(0, -20));
        await tester.pump();
        await a.up();
        await tester.pumpAndSettle();
        // If a number editor opened, leave it the way a user would.
        final cancel = find.byKey(const ValueKey('eq-number-cancel'));
        if (cancel.evaluate().isNotEmpty) {
          await tester.tap(cancel);
          await tester.pumpAndSettle();
        }
        final shown = _gain(container, 2);
        expect(shown, greaterThan(4));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
        await tester.pumpAndSettle();
        final stored = (await container.read(eqRepositoryProvider).load())
            .configuration
            .filters[2]
            .gainDb;
        expect(stored, shown);
        expect(
          _controller(container).interactionDiagnostics['graphEditing'],
          isFalse,
        );
        await _controller(container).undo();
        await tester.pumpAndSettle();
        expect(_gain(container, 2), 0);
      }, skip: !sqliteAvailable);
    }

    testWidgets(
      'on the Advanced Gain tile mid-drag never leaves stored != shown',
      (tester) async {
        const filter = EqFilter(frequencyHz: 1000);
        final container = await mount(
          tester,
          size: const Size(1280, 900),
          desktop: true,
          configuration: EqConfiguration(
            mode: EqMode.advanced,
            filters: const [filter],
          ),
        );
        final plot = tester.getRect(
          find.byKey(const ValueKey('eq-graph-plot')),
        );
        final handle =
            plot.topLeft + EqGraphGeometry.inside(plot.size).handle(filter);
        final a = await tester.startGesture(handle, pointer: 1);
        await a.moveBy(const Offset(0, -20));
        await tester.pump();
        await a.moveBy(const Offset(0, -20));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('eq-input-gain')));
        await tester.pump();
        await a.moveBy(const Offset(0, -20));
        await tester.pump();
        await a.up();
        await tester.pumpAndSettle();
        final cancel = find.byKey(const ValueKey('eq-number-cancel'));
        if (cancel.evaluate().isNotEmpty) {
          await tester.tap(cancel);
          await tester.pumpAndSettle();
        }
        final shown = _gain(container, 0);
        expect(shown, greaterThan(0));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
        await tester.pumpAndSettle();
        final stored = (await container.read(eqRepositoryProvider).load())
            .configuration
            .filters[0]
            .gainDb;
        expect(stored, shown);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('on the same column does not make the fader jump', (
      tester,
    ) async {
      final container = await _mount(tester);
      final a = await hold(tester, 2, pointer: 1);
      final first = _gain(container, 2);
      expect(first, greaterThan(0));
      // The second finger lands near the top of the same column and moves.
      final top = tester.getTopLeft(
        find.byKey(const ValueKey('eq-fader-track-2')),
      );
      final b = await tester.startGesture(
        top + const Offset(10, 4),
        pointer: 2,
      );
      await b.moveBy(const Offset(0, 6));
      await tester.pump();
      await b.moveBy(const Offset(0, 6));
      await tester.pump();
      expect(_gain(container, 2), first);
      // The first finger still owns the drag and adds its own movement.
      await a.moveBy(const Offset(0, -20));
      await tester.pump();
      expect(_gain(container, 2), greaterThan(first));
      await b.up();
      await a.up();
      await tester.pumpAndSettle();
      await _controller(container).undo();
      await tester.pumpAndSettle();
      expect(_gain(container, 2), 0);
      expect(_controller(container).canUndo, isFalse);
    }, skip: !sqliteAvailable);

    testWidgets('cancelled on the same column leaves the first drag alone', (
      tester,
    ) async {
      final container = await _mount(tester);
      final a = await hold(tester, 2, pointer: 1);
      final first = _gain(container, 2);
      final b = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('eq-fader-track-2'))),
        pointer: 2,
      );
      await b.cancel();
      await tester.pump();
      expect(_gain(container, 2), first);
      await a.moveBy(const Offset(0, -20));
      await tester.pump();
      expect(_gain(container, 2), greaterThan(first));
      await a.up();
      await tester.pumpAndSettle();
      expect(_gain(container, 2), greaterThan(first));
    }, skip: !sqliteAvailable);

    testWidgets('on another column leaves the selection alone mid-drag', (
      tester,
    ) async {
      await _mount(tester);
      await tester.tap(_fader(2));
      await tester.pumpAndSettle();
      final a = await hold(tester, 2, pointer: 1);
      await tester.tap(_fader(3));
      await tester.pump();
      expect(find.text('Mids · 1 kHz'), findsOneWidget);
      expect(find.text('Treble · 4 kHz'), findsNothing);
      await a.up();
      await tester.pumpAndSettle();
      await tester.tap(_fader(3));
      await tester.pumpAndSettle();
      expect(find.text('Treble · 4 kHz'), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  for (final liftedFirst in [true, false]) {
    testWidgets(
      'the − and + buttons work again after the bank unmounts mid-drag '
      '(finger ${liftedFirst ? 'lifted' : 'still down'} when the bank returns)',
      (tester) async {
        final container = await _mount(tester);
        await tester.tap(_fader(2));
        await tester.pumpAndSettle();
        final a = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('eq-fader-track-2'))),
          pointer: 1,
        );
        await a.moveBy(const Offset(0, -30));
        await tester.pump();
        await a.moveBy(const Offset(0, -30));
        await tester.pump();
        // A second finger switches to Advanced; the bank goes away without an
        // up event ever reaching it.
        await _controller(container).changeMode(EqMode.advanced);
        await tester.pumpAndSettle();
        if (liftedFirst) {
          await a.up();
          await tester.pumpAndSettle();
        }
        await _controller(container).changeMode(EqMode.simple);
        await tester.pumpAndSettle();
        if (!liftedFirst) {
          await a.up();
          await tester.pumpAndSettle();
        }
        await tester.tap(_fader(2));
        await tester.pumpAndSettle();
        final before = _gain(container, 2);
        await tester.tap(find.byKey(const ValueKey('eq-fader-plus')));
        await tester.pumpAndSettle();
        expect(_gain(container, 2), closeTo(before + .5, .001));
        // A fresh drag still works too.
        await _dragUp(tester, 2, .1);
        expect(_gain(container, 2), greaterThan(before + .5));
      },
      skip: !sqliteAvailable,
    );
  }

  testWidgets('nudge presses nothing while a drag or number entry is live', (
    tester,
  ) async {
    final container = await _mount(tester);
    final state = tester.state<EqEditorScreenState>(
      find.byType(EqEditorScreen),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('eq-fader-track-0'))),
    );
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    final during = _gain(container, 0);
    expect(during, greaterThan(0));
    expect(await state.nudge(up: true), isFalse);
    expect(_gain(container, 0), during);
    await gesture.up();
    await tester.pumpAndSettle();
    state.editNumber('preamp');
    await tester.pumpAndSettle();
    expect(await state.nudge(up: true), isFalse);
    unawaited(state.cancelNumber());
    await tester.pumpAndSettle();
    expect(await state.nudge(up: true), isTrue);
    await tester.pumpAndSettle();
    expect(_gain(container, 0), closeTo(during + .5, .001));
  }, skip: !sqliteAvailable);

  testWidgets('diagnostics nudge is Unavailable while a drag is live', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('navis_eq_fader_test_');
    addTearDown(() => root.deleteSync(recursive: true));
    final diagnostics = DiagnosticsPresentationController(
      artifactRoot: root,
      frameWaiter: () => tester.pumpAndSettle(),
    );
    final container = await mountView(tester, wrap: diagnostics.wrap);
    await _controller(container).discardChanges();
    await tester.pumpAndSettle();
    await diagnostics.activateEqualizerControl(action: 'open');
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('eq-fader-track-0'))),
    );
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    Object? error;
    try {
      await diagnostics.activateEqualizerControl(action: 'nudge', value: 'up');
    } on Object catch (e) {
      error = e;
    }
    expect(error, isA<DiagnosticsPresentationUnavailable>());
    await gesture.up();
    await tester.pumpAndSettle();
  }, skip: !sqliteAvailable);

  testWidgets(
    'profileGraph before the graph mounts is Unavailable, not a crash',
    (tester) async {
      await _mount(tester);
      final state = tester.state<EqEditorScreenState>(
        find.byType(EqEditorScreen),
      );
      expect(await state.profileGraph(0), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('the curve strip stays visible while a number is typed', (
    tester,
  ) async {
    await _mount(tester, size: const Size(1280, 900), desktop: true);
    await tester.tap(find.byKey(const ValueKey('eq-fader-gain')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('eq-edit-gain')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-fader-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-fader-bank')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('eq-number-cancel')));
    await tester.pumpAndSettle();
  }, skip: !sqliteAvailable);

  testWidgets(
    'Keep Draft then reopening shows the fader value; Discard in the resumed session restores it',
    (tester) async {
      final container = await mountView(
        tester,
        configuration: EqConfiguration.flat(),
      );
      await _controller(container).discardChanges();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eq-edit')));
      await tester.pumpAndSettle();
      await _dragUp(tester, 0, .25);
      final kept = _gain(container, 0);
      expect(kept, greaterThan(4));
      await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eq-close-keep-draft')));
      await tester.pumpAndSettle();
      expect(find.byType(EqEditorScreen), findsNothing);
      expect(find.text('Resume Editing'), findsOneWidget);
      // Reopen: the fader shows the kept value.
      await tester.tap(find.byKey(const ValueKey('eq-edit')));
      await tester.pumpAndSettle();
      expect(find.text(eqFaderGain(kept)), findsOneWidget);
      // Edit more in this resumed session, then Discard: back to the kept draft.
      await _dragUp(tester, 0, -.1);
      expect(_gain(container, 0), isNot(kept));
      expect(_gain(container, 0), greaterThan(0));
      await tester.tap(find.byKey(const ValueKey('eq-editor-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eq-close-discard')));
      await tester.pumpAndSettle();
      expect(find.byType(EqEditorScreen), findsNothing);
      expect(find.text('Resume Editing'), findsOneWidget);
      expect(_gain(container, 0), kept);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('Edit in Advanced asks first when an Advanced draft exists', (
    tester,
  ) async {
    final container = await _mount(tester);
    await _controller(container).changeMode(EqMode.advanced);
    await _controller(container).changeMode(EqMode.simple);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eq-edit-advanced')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_state(container).configuration.mode, EqMode.simple);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.mode, EqMode.simple);
    await tester.tap(find.byKey(const ValueKey('eq-edit-advanced')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume Advanced Draft'));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.mode, EqMode.advanced);
    expect(find.byKey(const ValueKey('eq-fader-bank')), findsNothing);
  }, skip: !sqliteAvailable);

  group('goldens', () {
    EqConfiguration shaped(EqMode mode) {
      final flat = EqConfiguration.flat(mode: mode);
      const gains = [4.5, 3.0, -2.0, 0.0, 1.5, 6.0, -4.5, 2.0, 0.0, -1.0];
      return flat.copyWith(
        filters: [
          for (var i = 0; i < flat.filters.length; i++)
            flat.filters[i].copyWith(gainDb: gains[i]),
        ],
      );
    }

    for (final (name, mode, size, desktop) in [
      ('eq_editor_fader5_dark_390', EqMode.simple, const Size(390, 844), false),
      (
        'eq_editor_fader10_dark_320',
        EqMode.tenBand,
        const Size(320, 720),
        false,
      ),
      (
        'eq_editor_fader10_dark_1280',
        EqMode.tenBand,
        const Size(1280, 900),
        true,
      ),
    ]) {
      testWidgets('golden: $name', (tester) async {
        await mount(
          tester,
          size: size,
          desktop: desktop,
          theme: buildDarkTheme(defaultColorSchemeSeedColor),
          configuration: shaped(mode),
        );
        await expectLater(
          find.byType(EqEditorScreen),
          matchesGoldenFile('goldens/$name.png'),
        );
      }, skip: !sqliteAvailable);
    }
  });
}
