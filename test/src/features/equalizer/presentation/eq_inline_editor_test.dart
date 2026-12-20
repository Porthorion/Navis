import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_editor.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_geometry.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import 'eq_test_harness.dart';

/// EQ3-D D2: on desktop the editor lives inside the Equalizer page's preset
/// card (no route); everything else keeps the full-screen route.
final _en = AppLocalizationsEn();

Finder get _edit => find.byKey(const ValueKey('eq-edit'));
Finder get _editor => find.byType(EqEditorScreen);

/// The Save button of the name prompt (the footer has its own Save).
Finder get _dialogSave =>
    find.descendant(of: find.byType(Dialog), matching: find.text(_en.eqSave));
Finder _key(String key) => find.byKey(ValueKey(key));
EqState _state(ProviderContainer c) => c.read(equalizerProvider).requireValue;
EqController _ctl(ProviderContainer c) => c.read(equalizerProvider.notifier);
EqEditorScreenState _screen(WidgetTester t) =>
    t.state<EqEditorScreenState>(_editor);

/// The page on a desktop window, the saved Flat preset (Simple faders) unless
/// [config] is given (then its draft stays).
Future<ProviderContainer> _page(
  WidgetTester tester, {
  Size size = const Size(952, 900),
  EqConfiguration? config,
  double scale = 1,
  DeviceGestureSettings? gestureSettings,
  ThemeData? theme,
  Widget? home,
  Widget Function(Widget child)? wrap,
}) async {
  final container = await mount(
    tester,
    gestureSettings: gestureSettings,
    size: size,
    desktop: true,
    scale: scale,
    theme: theme,
    configuration: config ?? EqConfiguration.flat(mode: EqMode.simple),
    home: home ?? const EqNoticeFrame(child: EqualizerScreen()),
    wrap: wrap,
  );
  if (config == null) {
    await _ctl(container).discardChanges();
    await tester.pumpAndSettle();
  }
  return container;
}

Future<void> _open(WidgetTester tester) async {
  await tester.ensureVisible(_edit);
  await tester.pump();
  await tester.tap(_edit);
  await tester.pumpAndSettle();
}

Future<void> _drag(WidgetTester tester, int band, double dy) async {
  await tester.drag(_key('eq-fader-$band'), Offset(0, dy));
  await tester.pumpAndSettle();
}

double _gain(ProviderContainer c, int band) =>
    _state(c).configuration.filters[band].gainDb;

void main() {
  testWidgets('desktop Edit opens the editor inside the page, not a route', (
    tester,
  ) async {
    await _page(tester);
    await _open(tester);
    expect(_editor, findsOneWidget);
    expect(Navigator.of(tester.element(_editor)).canPop(), isFalse);
    expect(_key('eq-preset-picker'), findsNothing);
    expect(find.text(_en.eqOutput), findsWidgets);
    expect(find.text(_en.eqEditingCopyOf('Flat')), findsOneWidget);
    expect(_key('eq-inline-done'), findsOneWidget);
    expect(_key('eq-editor-close'), findsNothing);
    expect(_key('eq-fader-minus'), findsNothing);
    expect(_key('eq-fader-plus'), findsNothing);
    // Built-in: only Save (a named copy), disabled until something changes.
    expect(find.text(_en.commonSave), findsOneWidget);
    expect(find.text(_en.eqSaveChanges), findsNothing);
    expect(tester.widget<FilledButton>(_key('eq-save')).onPressed, isNull);
  }, skip: !sqliteAvailable);

  testWidgets('tablet and phone keep the route editor', (tester) async {
    await mount(
      tester,
      size: const Size(1280, 800),
      home: const EqNoticeFrame(child: EqualizerScreen()),
    );
    await _open(tester);
    expect(_editor, findsOneWidget);
    expect(Navigator.of(tester.element(_editor)).canPop(), isTrue);
  }, skip: !sqliteAvailable);

  testWidgets('a fader drag is one undo entry, the header buttons undo it', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    await _drag(tester, 1, -60);
    final dragged = _gain(container, 1);
    expect(dragged, greaterThan(0));
    await tester.tap(_key('eq-undo'));
    await tester.pumpAndSettle();
    expect(_gain(container, 1), 0);
    expect(_ctl(container).canUndo, isFalse);
    await tester.tap(_key('eq-redo'));
    await tester.pumpAndSettle();
    expect(_gain(container, 1), dragged);
  }, skip: !sqliteAvailable);

  testWidgets('Save Changes saves a user preset and returns to the view', (
    tester,
  ) async {
    final container = await _page(tester);
    await _ctl(container).saveAs('Mine');
    await tester.pumpAndSettle();
    await _open(tester);
    expect(find.text(_en.commonSave), findsOneWidget);
    await _drag(tester, 1, -60);
    expect(find.text(_en.commonSave), findsOneWidget);
    await tester.tap(_key('eq-save'));
    await tester.pumpAndSettle();
    expect(_editor, findsNothing);
    expect(_state(container).hasDraft(_state(container).workspaceId), isFalse);
    expect(_state(container).selected!.configuration.filters[1].gainDb, 6.7);
    expect(tester.widget<FilledButton>(_edit).focusNode!.hasPrimaryFocus, true);
  }, skip: !sqliteAvailable);

  testWidgets(
    'Save as New prompts, selects the copy and leaves; cancel stays',
    (tester) async {
      final container = await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      await tester.tap(_key('eq-save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.eqCancel));
      await tester.pumpAndSettle();
      expect(_editor, findsOneWidget);
      await tester.tap(_key('eq-save'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, 'Copy one');
      await tester.tap(_dialogSave);
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(_state(container).selected?.name, 'Copy one');
      expect(_gain(container, 1), 6.7);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'an edited user preset shows discard, Save and a Save as New menu, '
    'and Save says where it went',
    (tester) async {
      final container = await _page(tester);
      await _ctl(container).saveAs('Mine');
      await tester.pumpAndSettle();
      await _open(tester);
      expect(_key('eq-inline-done'), findsOneWidget);
      await _drag(tester, 1, -60);
      expect(_key('eq-inline-done'), findsNothing);
      expect(_key('eq-inline-discard'), findsOneWidget);
      expect(_key('eq-save'), findsOneWidget);
      expect(find.text(_en.commonSave), findsOneWidget);
      expect(_key('eq-save-menu'), findsOneWidget);
      await tester.tap(_key('eq-save'));
      await tester.pumpAndSettle();
      expect(find.text(_en.appearanceLooksSaved('Mine')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    },
    skip: !sqliteAvailable,
  );

  testWidgets('the Save menu offers Save as New and opens the name prompt', (
    tester,
  ) async {
    final container = await _page(tester);
    await _ctl(container).saveAs('Mine');
    await tester.pumpAndSettle();
    await _open(tester);
    await _drag(tester, 1, -60);
    await tester.tap(_key('eq-save-menu'));
    await tester.pumpAndSettle();
    await tester.tap(_key('eq-save-as-new'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Second');
    await tester.tap(_dialogSave);
    await tester.pumpAndSettle();
    expect(_state(container).selected?.name, 'Second');
    expect(find.text(_en.appearanceLooksSaved('Second')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  }, skip: !sqliteAvailable);

  testWidgets('a built-in preset has no menu; Save opens the name prompt', (
    tester,
  ) async {
    await _page(tester);
    await _open(tester);
    await _drag(tester, 1, -60);
    expect(_key('eq-save-menu'), findsNothing);
    await tester.tap(_key('eq-save'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsWidgets);
    await tester.tap(find.text(_en.eqCancel));
    await tester.pumpAndSettle();
    expect(find.text(_en.appearanceLooksSaved('Flat')), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('Edit in Advanced "copy" keeps editing inline', (tester) async {
    final container = await _page(tester);
    await _ctl(container).changeMode(EqMode.advanced);
    await _ctl(container).changeMode(EqMode.simple);
    await tester.pumpAndSettle();
    await _open(tester);
    final before = _state(container).workspaceId;
    await tester.tap(_key('eq-edit-advanced'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_en.eqCreateCurvePreset));
    await tester.pumpAndSettle();
    await tester.tap(_dialogSave);
    await tester.pumpAndSettle();
    expect(_state(container).workspaceId, isNot(before));
    expect(_editor, findsOneWidget);
    expect(_state(container).configuration.mode, EqMode.advanced);
  }, skip: !sqliteAvailable);

  testWidgets(
    'Discard drops the whole draft; Done without a draft just leaves',
    (tester) async {
      final container = await _page(tester);
      await _open(tester);
      await tester.tap(_key('eq-inline-done'));
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(find.text(_en.eqDiscardChanges), findsNothing);
      await _open(tester);
      await _drag(tester, 1, -60);
      await tester.tap(_key('eq-inline-discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, _en.eqDiscardChanges));
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(
        _state(container).hasDraft(_state(container).workspaceId),
        isFalse,
      );
      expect(find.text(_en.eqResumeEditing), findsNothing);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('leaving the page mid-edit keeps the draft; Resume reopens it', (
    tester,
  ) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    final container = await _page(
      tester,
      wrap: (child) => ValueListenableBuilder<bool>(
        valueListenable: show,
        builder: (_, shown, _) => shown ? child : const SizedBox(),
      ),
    );
    await _open(tester);
    await _drag(tester, 1, -60);
    show.value = false;
    await tester.pumpAndSettle();
    expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
    show.value = true;
    await tester.pumpAndSettle();
    expect(_editor, findsNothing);
    expect(find.text(_en.eqResumeEditing), findsOneWidget);
    await _open(tester);
    expect(_gain(container, 1), 6.7);
    expect(_editor, findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('leaving mid-drag persists the dragged value', (tester) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    final container = await _page(
      tester,
      wrap: (child) => ValueListenableBuilder<bool>(
        valueListenable: show,
        builder: (_, shown, _) => shown ? child : const SizedBox(),
      ),
    );
    await _open(tester);
    final g = await tester.startGesture(tester.getCenter(_key('eq-fader-1')));
    await g.moveBy(const Offset(0, -40));
    await g.moveBy(const Offset(0, -40));
    await tester.pump();
    show.value = false;
    await tester.pumpAndSettle();
    await g.up();
    expect(_gain(container, 1), isNot(0));
    expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
  }, skip: !sqliteAvailable);

  testWidgets('an outside preset switch ends the edit, keeps the old draft', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    await _drag(tester, 1, -60);
    final oldId = _state(container).workspaceId;
    await _ctl(container).selectPreset(EqPreset.builtIns[2]);
    await tester.pumpAndSettle();
    expect(_editor, findsNothing);
    expect(_state(container).hasDraft(oldId), isTrue);
    expect(
      tester.widget<FilledButton>(_edit).focusNode!.hasPrimaryFocus,
      false,
    );
  }, skip: !sqliteAvailable);

  testWidgets('an outside switch while a number is open drops the entry', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    _screen(tester).editNumber(EqParameter.preamp);
    await tester.pumpAndSettle();
    await tester.enterText(_key('eq-edit-preamp'), '4.5');
    await tester.pump();
    final oldId = _state(container).workspaceId;
    final other = EqPreset.builtIns[2];
    await _ctl(container).selectPreset(other);
    await tester.pumpAndSettle();
    expect(_editor, findsNothing);
    expect(_state(container).configuration, other.configuration);
    expect(_state(container).workspaces[oldId]?.configuration.preampDb ?? 0, 0);
  }, skip: !sqliteAvailable);

  testWidgets('resizing across the breakpoint keeps the session and typing', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    final state = _screen(tester);
    state.editNumber(EqParameter.preamp);
    await tester.pumpAndSettle();
    await tester.enterText(_key('eq-edit-preamp'), '4.5');
    await tester.pump();
    for (final w in [632.0, 952.0]) {
      setAdaptiveTestViewport(tester, Size(w, 900));
      await tester.pumpAndSettle();
      expect(identical(_screen(tester), state), isTrue);
      expect(find.text('4.5'), findsOneWidget);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.controller.text, '4.5');
      expect(field.focusNode.hasPrimaryFocus, isTrue);
    }
    await tester.tap(_key('eq-number-done'));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.preampDb, 4.5);
    // Mid-drag resize: one undo entry, no open session.
    await _ctl(container).discardChanges();
    await tester.pumpAndSettle();
    final g = await tester.startGesture(tester.getCenter(_key('eq-fader-1')));
    await g.moveBy(const Offset(0, -30));
    setAdaptiveTestViewport(tester, const Size(632, 900));
    await tester.pump();
    await g.moveBy(const Offset(0, -30));
    await g.up();
    await tester.pumpAndSettle();
    expect(identical(_screen(tester), state), isTrue);
    await _ctl(container).undo();
    expect(_ctl(container).canUndo, isFalse);
  }, skip: !sqliteAvailable);

  testWidgets('Off still edits; the master switch is not an edit', (
    tester,
  ) async {
    final container = await _page(tester);
    await _ctl(container).setEnabled(enabled: false);
    await tester.pumpAndSettle();
    await _open(tester);
    await _drag(tester, 1, -60);
    expect(_gain(container, 1), isNot(0));
    await tester.tap(_key('eq-enable'));
    await tester.pumpAndSettle();
    expect(_state(container).configuration.enabled, isTrue);
    expect(_editor, findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('Reset and Automatic Headroom are disabled while editing', (
    tester,
  ) async {
    await _page(tester);
    OutlinedButton reset() => tester.widget(
      find.ancestor(
        of: find.text(_en.eqReset),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(reset().onPressed, isNotNull);
    await _open(tester);
    expect(reset().onPressed, isNull);
    expect(
      tester
          .widget<NavisSwitchListTile>(find.byType(NavisSwitchListTile))
          .onChanged,
      isNull,
    );
    _screen(tester).editNumber(EqParameter.preamp);
    await tester.pumpAndSettle();
    expect(reset().onPressed, isNull);
    unawaited(_screen(tester).cancelNumber());
    await tester.pumpAndSettle();
  }, skip: !sqliteAvailable);

  testWidgets('toggling the master switch mid number entry closes the entry', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    _screen(tester).editNumber(EqParameter.preamp);
    await tester.pumpAndSettle();
    await tester.enterText(_key('eq-edit-preamp'), '4.5');
    await tester.tap(_key('eq-enable'));
    await tester.pumpAndSettle();
    expect(_key('eq-edit-preamp'), findsNothing);
    expect(_editor, findsOneWidget);
    expect(_state(container).configuration.preampDb, 0);
  }, skip: !sqliteAvailable);

  testWidgets('number entry: Enter applies, Escape cancels and stays editing', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    _screen(tester).editNumber(EqParameter.preamp);
    await tester.pumpAndSettle();
    expect(desktopFocusedTextInputClearsOnEscape(), isTrue);
    await tester.enterText(_key('eq-edit-preamp'), '3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_state(container).configuration.preampDb, 3);
    _screen(tester).editNumber(EqParameter.preamp);
    await tester.pumpAndSettle();
    await tester.enterText(_key('eq-edit-preamp'), '5');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('eq-edit-preamp'), findsNothing);
    expect(_editor, findsOneWidget);
    expect(_state(container).configuration.preampDb, 3);
  }, skip: !sqliteAvailable);

  testWidgets('a focused fader counts as a focused control for the shell', (
    tester,
  ) async {
    await _page(tester);
    await _open(tester);
    await tester.tap(_key('eq-fader-1'));
    await tester.pumpAndSettle();
    expect(desktopCommandBlockedByFocusedControl(), isTrue);
  }, skip: !sqliteAvailable);

  testWidgets(
    'Advanced inline: bounded graph, no nested scroll, page scrolls',
    (tester) async {
      await _page(
        tester,
        size: const Size(952, 700),
        config: eqPrecisionFixture,
      );
      await _open(tester);
      final height = tester.getSize(find.byType(EqGraphEditor)).height;
      expect(height, inInclusiveRange(240, 340));
      // Only the page scrolls: the embedded inspector list never does.
      final scrollables = find.byWidgetPredicate(
        (w) => w is Scrollable && w.physics is! NeverScrollableScrollPhysics,
      );
      expect(scrollables, findsOneWidget);
      expect(_key('eq-add-band'), findsOneWidget);
      await tester.ensureVisible(_key('eq-add-band'));
      await tester.pump();
      await tester.tap(_key('eq-add-band'));
      await tester.pumpAndSettle();
      expect(find.byType(EqEditorScreen), findsOneWidget);
      final scroll = tester.state<ScrollableState>(scrollables);
      expect(scroll.position.maxScrollExtent, greaterThan(0));
    },
    skip: !sqliteAvailable,
  );

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets('a fader drag with ${kind.name} does not scroll the page', (
      tester,
    ) async {
      final container = await _page(
        tester,
        home: Builder(
          builder: (context) => ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse},
            ),
            child: const EqNoticeFrame(child: EqualizerScreen()),
          ),
        ),
      );
      await _open(tester);
      setAdaptiveTestViewport(tester, const Size(952, 520));
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      await tester.drag(_key('eq-fader-1'), const Offset(0, -60), kind: kind);
      await tester.pumpAndSettle();
      expect(_gain(container, 1), greaterThan(0));
      expect(scroll.position.pixels, 0);
    }, skip: !sqliteAvailable);
  }

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets(
      'a graph node drag with ${kind.name} does not scroll the page',
      (tester) async {
        final container = await _page(
          tester,
          config: eqPrecisionFixture,
          home: Builder(
            builder: (context) => ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse},
              ),
              child: const EqNoticeFrame(child: EqualizerScreen()),
            ),
          ),
        );
        await _open(tester);
        setAdaptiveTestViewport(tester, const Size(952, 520));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('eq-graph-plot'));
        await tester.pumpAndSettle();
        final scroll = tester.state<ScrollableState>(
          find.byWidgetPredicate(
            (w) =>
                w is Scrollable && w.physics is! NeverScrollableScrollPhysics,
          ),
        );
        final before = scroll.position.pixels;
        final saved = _state(container).configuration.filters.first.gainDb;
        final plot = tester.getRect(_key('eq-graph-plot'));
        final from =
            plot.topLeft +
            EqGraphGeometry.inside(plot.size)
                .handle(_state(container).configuration.filters.first);
        // Realistic small steps: the pointer crosses the scroll slop first.
        final g = await tester.startGesture(from, kind: kind);
        for (var i = 0; i < 12; i++) {
          await g.moveBy(const Offset(0, -5));
          await tester.pump();
        }
        await g.up();
        await tester.pumpAndSettle();
        expect(_gain(container, 0), isNot(saved));
        expect(scroll.position.pixels, before);
      },
      skip: !sqliteAvailable,
    );
  }

  testWidgets('a small touch drag moves the node at the device touch slop', (
    tester,
  ) async {
    final container = await _page(
      tester,
      config: eqPrecisionFixture,
      gestureSettings: const DeviceGestureSettings(touchSlop: 4),
    );
    await _open(tester);
    await tester.ensureVisible(_key('eq-graph-plot'));
    await tester.pumpAndSettle();
    final saved = _gain(container, 0);
    final plot = tester.getRect(_key('eq-graph-plot'));
    final from =
        plot.topLeft +
        EqGraphGeometry.inside(plot.size)
            .handle(_state(container).configuration.filters.first);
    final g = await tester.startGesture(from);
    await g.moveBy(const Offset(0, -4));
    await tester.pump();
    await g.moveBy(const Offset(0, -6));
    await tester.pump();
    // The move that wins the arena only starts the drag; this one updates it.
    await g.moveBy(const Offset(0, -6));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(_gain(container, 0), isNot(saved));
  }, skip: !sqliteAvailable);

  testWidgets('an outside switch during the Save as New prompt saves nothing', (
    tester,
  ) async {
    final container = await _page(tester);
    await _open(tester);
    await _drag(tester, 1, -60);
    final oldId = _state(container).workspaceId;
    await tester.tap(_key('eq-save'));
    await tester.pumpAndSettle();
    await _ctl(container).selectPreset(EqPreset.builtIns[2]);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Mine');
    await tester.tap(_dialogSave);
    await tester.pumpAndSettle();
    expect(_editor, findsNothing);
    expect(_state(container).presets.any((p) => p.name == 'Mine'), isFalse);
    expect(_state(container).hasDraft(oldId), isTrue);
  }, skip: !sqliteAvailable);

  testWidgets('text 2.0 and narrow panes do not overflow', (tester) async {
    for (final size in [const Size(632, 900), const Size(952, 900)]) {
      await _page(tester, size: size, scale: 2);
      await _open(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  }, skip: !sqliteAvailable);

  testWidgets(
    'diagnostics close: discard drops the draft, keep and none keep it',
    (tester) async {
      final container = await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      unawaited(_screen(tester).requestClose(interactive: false));
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
      await _open(tester);
      _screen(tester).editNumber(EqParameter.preamp);
      await tester.pumpAndSettle();
      await tester.enterText(_key('eq-edit-preamp'), '4.5');
      await tester.pump();
      unawaited(_screen(tester).requestClose(interactive: false));
      await tester.pumpAndSettle();
      expect(_editor, findsOneWidget); // first close only cancels the number
      expect(_key('eq-edit-preamp'), findsNothing);
      expect(_state(container).configuration.preampDb, 0);
      unawaited(
        _screen(tester).requestClose(answer: 'discard', interactive: false),
      );
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(
        _state(container).hasDraft(_state(container).workspaceId),
        isFalse,
      );
    },
    skip: !sqliteAvailable,
  );

  testWidgets('onExit fires once when a footer exit and a switch race', (
    tester,
  ) async {
    var exits = 0;
    final container = await _page(
      tester,
      home: EqNoticeFrame(
        child: Scaffold(
          body: EqEditorScreen(onExit: ({required refocus}) => exits++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(_screen(tester).requestClose(interactive: false));
    unawaited(_screen(tester).requestClose(interactive: false));
    await _ctl(container).selectPreset(EqPreset.builtIns[2]);
    await tester.pumpAndSettle();
    expect(exits, 1);
  }, skip: !sqliteAvailable);

  testWidgets(
    'engine reload mid-edit drops the editor, Resume Editing returns',
    (tester) async {
      final container = await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      container.invalidate(equalizerProvider);
      await tester.pump(); // the loading frame ends the session
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(find.text(_en.eqResumeEditing), findsOneWidget);
      expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'Back as the Mini Player fallback page keeps the draft, no prompt',
    (tester) async {
      final container = await _page(
        tester,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const EqualizerScreen()),
            ),
            child: const Text('go'),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await _open(tester);
      await _drag(tester, 1, -60);
      final popped = await Navigator.of(tester.element(_editor)).maybePop();
      await tester.pumpAndSettle();
      expect(popped, isTrue);
      expect(find.text('go'), findsOneWidget);
      expect(_state(container).hasDraft(_state(container).workspaceId), isTrue);
    },
    skip: !sqliteAvailable,
  );

  group('D3 desktop affordances', () {
    final tenBand = EqConfiguration.flat(mode: EqMode.tenBand);

    /// A mouse wheel over the point of [target].
    Future<TestPointer> wheel(
      WidgetTester tester,
      Finder target,
      double dy, {
      TestPointer? pointer,
    }) async {
      final p = pointer ?? TestPointer(7, PointerDeviceKind.mouse);
      if (pointer == null) {
        await tester.sendEventToBinding(p.hover(tester.getCenter(target)));
      }
      await tester.sendEventToBinding(p.scroll(Offset(0, dy)));
      await tester.pump();
      return p;
    }

    Future<void> keys(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool control = false,
      bool meta = false,
      bool shift = false,
    }) async {
      if (control)
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('wheel: three -50 px events are +1.5 dB and one undo entry', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      final p = await wheel(tester, _key('eq-fader-1'), -50);
      await wheel(tester, _key('eq-fader-1'), -50, pointer: p);
      await wheel(tester, _key('eq-fader-1'), -50, pointer: p);
      expect(_gain(container, 1), 1.5);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(_gain(container, 1), 1.5);
      await tester.tap(_key('eq-undo'));
      await tester.pumpAndSettle();
      expect(_gain(container, 1), 0);
      expect(_ctl(container).canUndo, isFalse);
    }, skip: !sqliteAvailable);

    testWidgets('wheel: Shift steps 0.1 dB and a notch down cuts', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final p = await wheel(tester, _key('eq-fader-2'), -50);
      await wheel(tester, _key('eq-fader-2'), -50, pointer: p);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(_gain(container, 2), .2);
      await wheel(tester, _key('eq-fader-2'), 100, pointer: p);
      expect(_gain(container, 2), -.8);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }, skip: !sqliteAvailable);

    testWidgets('wheel: a drag during a live wheel commits it first', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      await wheel(tester, _key('eq-fader-1'), -100);
      expect(_gain(container, 1), 1.0);
      await _drag(tester, 3, -60);
      expect(_gain(container, 1), 1.0);
      expect(_gain(container, 3), greaterThan(0));
      await tester.tap(_key('eq-undo'));
      await tester.pumpAndSettle();
      expect(_gain(container, 3), 0);
      expect(_gain(container, 1), 1.0);
      await tester.tap(_key('eq-undo'));
      await tester.pumpAndSettle();
      expect(_gain(container, 1), 0);
    }, skip: !sqliteAvailable);

    testWidgets('wheel: ignored while a number is typed, the page scrolls', (
      tester,
    ) async {
      final container = await _page(
        tester,
        size: const Size(952, 500),
        config: tenBand,
      );
      await _open(tester);
      _screen(tester).editNumber(EqParameter.preamp);
      await tester.pumpAndSettle();
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final before = scroll.pixels;
      await wheel(tester, _key('eq-fader-1'), 200);
      await tester.pumpAndSettle();
      expect(_gain(container, 1), 0);
      expect(scroll.pixels, greaterThan(before));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }, skip: !sqliteAvailable);

    testWidgets('wheel over a fader does not scroll the page', (tester) async {
      await _page(tester, size: const Size(952, 500), config: tenBand);
      await _open(tester);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final before = scroll.pixels;
      await wheel(tester, _key('eq-fader-1'), 200);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(scroll.pixels, before);
    }, skip: !sqliteAvailable);

    testWidgets('clicking a value types it; Enter and F2 on a column too', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      expect(_key('eq-fader-value-4'), findsOneWidget);
      await tester.tap(_key('eq-fader-value-4'));
      await tester.pumpAndSettle();
      expect(_key('eq-edit-gain'), findsOneWidget);
      await tester.enterText(_key('eq-edit-gain'), '4.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_gain(container, 4), 4.5);
      expect(_key('eq-edit-gain'), findsNothing);
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.f2]) {
        await tester.tap(_key('eq-fader-5'));
        await tester.pumpAndSettle();
        await keys(tester, key);
        expect(_key('eq-edit-gain'), findsOneWidget, reason: '$key');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_key('eq-edit-gain'), findsNothing);
      }
    }, skip: !sqliteAvailable);

    testWidgets('route and phone faders have no wheel, value tap or Enter', (
      tester,
    ) async {
      final container = await mount(
        tester,
        size: const Size(1280, 900),
        configuration: tenBand,
      );
      expect(_key('eq-fader-value-1'), findsNothing);
      await wheel(tester, _key('eq-fader-1'), -100);
      await tester.pump(const Duration(milliseconds: 500));
      expect(_gain(container, 1), 0);
      await tester.tap(_key('eq-fader-1'));
      await tester.pumpAndSettle();
      await keys(tester, LogicalKeyboardKey.enter);
      expect(_key('eq-edit-gain'), findsNothing);
      expect(find.text(_en.eqFaderHint), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('inline hint names the desktop gestures', (tester) async {
      await _page(tester);
      await _open(tester);
      expect(find.text(_en.eqFaderHintDesktop), findsOneWidget);
      expect(find.text(_en.eqFaderHint), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('hovering a column rings it', (tester) async {
      await _page(tester);
      await _open(tester);
      BoxBorder? ring() =>
          (tester.widget<DecoratedBox>(_key('eq-fader-ring-2')).decoration
                  as BoxDecoration)
              .border;
      expect(ring(), isNull);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_key('eq-fader-2')));
      await tester.pump();
      expect(ring(), isNotNull);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(ring(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('Ctrl+Z undoes, Ctrl+Shift+Z and Ctrl+Y redo', (tester) async {
      final container = await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      final dragged = _gain(container, 1);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      expect(_gain(container, 1), 0);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true, shift: true);
      expect(_gain(container, 1), dragged);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      await keys(tester, LogicalKeyboardKey.keyY, control: true);
      expect(_gain(container, 1), dragged);
    }, skip: !sqliteAvailable);

    testWidgets('Cmd+Z and Cmd+Shift+Z on macOS, Ctrl does nothing there', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final container = await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      final dragged = _gain(container, 1);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      expect(_gain(container, 1), dragged);
      await keys(tester, LogicalKeyboardKey.keyZ, meta: true);
      expect(_gain(container, 1), 0);
      await keys(tester, LogicalKeyboardKey.keyZ, meta: true, shift: true);
      expect(_gain(container, 1), dragged);
      debugDefaultTargetPlatformOverride = null;
    }, skip: !sqliteAvailable);

    testWidgets('Ctrl+S saves a user preset; clean it does nothing', (
      tester,
    ) async {
      final container = await _page(tester);
      await _ctl(container).saveAs('Mine');
      await tester.pumpAndSettle();
      await _open(tester);
      await keys(tester, LogicalKeyboardKey.keyS, control: true);
      expect(_editor, findsOneWidget, reason: 'clean: no-op');
      await _drag(tester, 1, -60);
      final dragged = _gain(container, 1);
      await keys(tester, LogicalKeyboardKey.keyS, control: true);
      expect(_editor, findsNothing, reason: 'saved and back to the view');
      expect(
        _state(container).selected?.configuration.filters[1].gainDb,
        dragged,
      );
    }, skip: !sqliteAvailable);

    testWidgets('Ctrl+S on a built-in opens the Save as New prompt', (
      tester,
    ) async {
      await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      await keys(tester, LogicalKeyboardKey.keyS, control: true);
      expect(find.byType(TextField), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets(
      'Ctrl+Z right after a fader wheel undoes it on the first press',
      (tester) async {
        final container = await _page(tester, config: tenBand);
        await _open(tester);
        await wheel(tester, _key('eq-fader-1'), -100);
        expect(_gain(container, 1), 1.0);
        expect(_ctl(container).canUndo, isFalse, reason: 'wheel still live');
        await keys(tester, LogicalKeyboardKey.keyZ, control: true);
        expect(_gain(container, 1), 0);
        await keys(tester, LogicalKeyboardKey.keyZ, control: true, shift: true);
        expect(_gain(container, 1), 1.0);
      },
      skip: !sqliteAvailable,
    );

    testWidgets(
      'Ctrl+Z right after a graph Q wheel undoes it on the first press',
      (tester) async {
        final container = await _page(tester, config: eqPrecisionFixture);
        await _open(tester);
        await tester.ensureVisible(_key('eq-graph-plot'));
        await tester.pumpAndSettle();
        final before = _state(container).configuration;
        final plot = tester.getRect(_key('eq-graph-plot'));
        final at =
            plot.topLeft +
            EqGraphGeometry.inside(plot.size).handle(before.filters.first);
        final p = TestPointer(9, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(p.hover(at));
        await tester.sendEventToBinding(p.scroll(const Offset(0, -100)));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          _state(container).configuration.filters.first.q,
          greaterThan(before.filters.first.q),
        );
        expect(_ctl(container).canUndo, isFalse, reason: 'wheel still live');
        await keys(tester, LogicalKeyboardKey.keyZ, control: true);
        expect(_state(container).configuration, before);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('a held Ctrl+S (key repeat) opens one Save as New prompt', (
      tester,
    ) async {
      await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(Dialog), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('inside the number field Ctrl+Z is not an EQ undo', (
      tester,
    ) async {
      final container = await _page(tester);
      await _open(tester);
      await _drag(tester, 1, -60);
      final dragged = _gain(container, 1);
      await tester.tap(_key('eq-fader-value-2'));
      await tester.pumpAndSettle();
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      expect(_gain(container, 1), dragged);
      expect(_key('eq-edit-gain'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }, skip: !sqliteAvailable);

    testWidgets('the route editor binds no shortcuts', (tester) async {
      final container = await mount(
        tester,
        size: const Size(1280, 900),
        configuration: EqConfiguration.flat(mode: EqMode.simple),
      );
      await _drag(tester, 1, -60);
      final dragged = _gain(container, 1);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      expect(_gain(container, 1), dragged);
    }, skip: !sqliteAvailable);

    testWidgets('Undo, Redo and Save tooltips show the keys', (tester) async {
      await _page(tester);
      await _open(tester);
      Future<String?> tip(String key) async =>
          tester.widget<IconButton>(_key(key)).tooltip;
      expect(await tip('eq-undo'), _en.eqShortcutTooltip(_en.eqUndo, 'Ctrl+Z'));
      expect(
        await tip('eq-redo'),
        _en.eqShortcutTooltip(_en.eqRedo, 'Ctrl+Shift+Z'),
      );
      expect(
        find.byTooltip(_en.eqShortcutTooltip(_en.commonSave, 'Ctrl+S')),
        findsOneWidget,
      );
    }, skip: !sqliteAvailable);

    testWidgets('Undo during a live wheel keeps the wheel its own entry', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      await _drag(tester, 3, -60);
      final dragged = _gain(container, 3);
      await wheel(tester, _key('eq-fader-1'), -100);
      expect(_gain(container, 1), 1.0);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      expect(_gain(container, 1), 0);
      expect(_gain(container, 3), dragged);
    }, skip: !sqliteAvailable);

    testWidgets('an arrow step during a live wheel is not dropped', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      await tester.tap(_key('eq-fader-1'));
      await tester.pumpAndSettle();
      await wheel(tester, _key('eq-fader-1'), -100);
      await keys(tester, LogicalKeyboardKey.arrowUp);
      expect(_gain(container, 1), 1.5);
    }, skip: !sqliteAvailable);

    testWidgets('shortcuts work again after a typed number commits', (
      tester,
    ) async {
      final container = await _page(tester, config: tenBand);
      await _open(tester);
      await tester.tap(_key('eq-fader-value-4'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('eq-edit-gain'), '4.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_gain(container, 4), 4.5);
      await keys(tester, LogicalKeyboardKey.keyZ, control: true);
      expect(_gain(container, 4), 0);
    }, skip: !sqliteAvailable);

    testWidgets('PageUp and PageDown move a focused fader by 3 dB', (
      tester,
    ) async {
      final container = await mount(
        tester,
        size: const Size(1280, 900),
        configuration: EqConfiguration.flat(mode: EqMode.simple),
      );
      await tester.tap(_key('eq-fader-1'));
      await tester.pumpAndSettle();
      await keys(tester, LogicalKeyboardKey.pageUp);
      expect(_gain(container, 1), 3);
      await keys(tester, LogicalKeyboardKey.pageDown);
      await keys(tester, LogicalKeyboardKey.pageDown);
      expect(_gain(container, 1), -3);
      expect(_ctl(container).canUndo, isTrue);
    }, skip: !sqliteAvailable);
  });

  group('goldens', () {
    final dark = buildDarkTheme(defaultColorSchemeSeedColor);
    final light = buildLightTheme(defaultColorSchemeSeedColor);
    Future<void> shot(WidgetTester tester, String name) async {
      await _open(tester);
      // `_open` scrolled the Edit button into view: shoot from the top.
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pump();
      await expectLater(
        find.byType(EqualizerScreen),
        matchesGoldenFile('goldens/$name.png'),
      );
    }

    testWidgets('inline Ten Band faders, dark, 1280', (tester) async {
      final flat = EqConfiguration.flat(mode: EqMode.tenBand);
      const gains = [4.0, 3.0, 1.5, 0.0, -1.0, -2.0, 0.0, 1.0, 2.5, 3.5];
      await _page(
        tester,
        theme: dark,
        config: flat.copyWith(
          filters: [
            for (var i = 0; i < flat.filters.length; i++)
              flat.filters[i].copyWith(gainDb: gains[i]),
          ],
        ),
      );
      await shot(tester, 'eq_inline_fader10_dark_1280_pane');
    }, skip: !sqliteAvailable);

    testWidgets('inline Advanced, dark, 1280', (tester) async {
      await _page(
        tester,
        size: const Size(952, 1100),
        theme: dark,
        config: eqPrecisionFixture,
      );
      await shot(tester, 'eq_inline_advanced_dark_1280_pane');
    }, skip: !sqliteAvailable);

    testWidgets('inline built-in Simple faders, light, 960', (tester) async {
      await _page(tester, size: const Size(632, 900), theme: light);
      await shot(tester, 'eq_inline_fader5_builtin_light_960_pane');
    }, skip: !sqliteAvailable);
  });
}
