import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_eq_controller.dart';
import '../../../../helpers/test_theme.dart';

// EQ3-D: the Choose a Preset popover on desktop answers Down/Up/Enter/Escape.

final _popover = find.byKey(const ValueKey<String>('desktopAnchoredPopover'));
final _picker = find.byKey(const ValueKey('eq-preset-picker'));

Future<FakeEqController> _pump(WidgetTester tester) async {
  const size = Size(1280, 800);
  setAdaptiveTestViewport(tester, size);
  final fake = FakeEqController(
    initial: EqState(
      configuration: EqConfiguration.flat(),
      presets: [
        EqPreset(
          id: 'warm',
          name: 'Warm',
          configuration: EqConfiguration.flat(),
        ),
        EqPreset(
          id: 'bright',
          name: 'Bright',
          configuration: EqConfiguration.flat(),
        ),
      ],
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        audioHandlerProvider.overrideWithValue(null),
        eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
        equalizerProvider.overrideWith(() => fake),
      ],
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: true,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
          child: child!,
        ),
        home: const EqualizerScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

String _focus() {
  final f = FocusManager.instance.primaryFocus;
  final keys = <String>[];
  f?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k != null) keys.add('$k');
    return keys.length < 3;
  });
  return '${f?.debugLabel} ${f?.context?.widget.runtimeType} $keys';
}

bool _onPresetField() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<InkWell>()
        ?.key ==
    const ValueKey('eq-preset-picker');

void main() {
  setUp(() {
    debugDesktopRuntimeOverride = true;
    addTearDown(() => debugDesktopRuntimeOverride = null);
  });

  for (final byKeyboard in [false, true]) {
    final how = byKeyboard ? 'keyboard' : 'click';
    group('opened by $how', () {
      Future<void> open(WidgetTester tester) async {
        if (byKeyboard) {
          // Tab to the Preset field, then Enter.
          for (
            var i = 0;
            i < 40 && !_focus().contains('eq-preset-picker');
            i++
          ) {
            await _key(tester, LogicalKeyboardKey.tab);
          }
          expect(_focus(), contains('eq-preset-picker'));
          await tester.pump();
          await _key(tester, LogicalKeyboardKey.enter);
        } else {
          await tester.tap(_picker);
          await tester.pumpAndSettle();
        }
        expect(_popover, findsOneWidget);
      }

      testWidgets('Down moves focus, Enter applies the focused preset', (
        tester,
      ) async {
        final fake = await _pump(tester);
        await open(tester);
        for (var i = 0; i < 12 && !_focus().contains('eq-preset-warm'); i++) {
          await _key(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(_focus(), contains('eq-preset-warm'));
        await _key(tester, LogicalKeyboardKey.enter);
        expect(
          fake.calls.where((c) => c.startsWith('select:')),
          hasLength(1),
          reason: 'Enter applies a preset: ${_focus()}',
        );
        expect(_popover, findsNothing, reason: 'applying closes the popover');
      });

      testWidgets('Escape closes and returns focus to the Preset field', (
        tester,
      ) async {
        await _pump(tester);
        await open(tester);
        await _key(tester, LogicalKeyboardKey.arrowDown);
        await _key(tester, LogicalKeyboardKey.arrowUp);
        await _key(tester, LogicalKeyboardKey.escape);
        expect(_popover, findsNothing);
        final focus = FocusManager.instance.primaryFocus;
        expect(
          focus?.context?.findAncestorWidgetOfExactType<InkWell>()?.key,
          const ValueKey('eq-preset-picker'),
          reason: 'focus after Escape: ${_focus()}',
        );
      });
    });
  }

  for (final (how, close) in <(String, Future<void> Function(WidgetTester))>[
    (
      'picking a preset',
      (tester) => tester.tap(find.byKey(const ValueKey('eq-preset-warm'))),
    ),
    ('clicking outside', (tester) => tester.tapAt(const Offset(4, 4))),
  ]) {
    testWidgets('closed by $how, the Preset field takes no focus', (
      tester,
    ) async {
      await _pump(tester);
      await tester.tap(_picker);
      await tester.pumpAndSettle();
      await close(tester);
      await tester.pumpAndSettle();
      expect(_popover, findsNothing);
      expect(_onPresetField(), isFalse, reason: _focus());
    });
  }

  testWidgets('opened by click, Enter returns focus to the Preset field', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(_picker);
    await tester.pumpAndSettle();
    for (var i = 0; i < 12 && !_focus().contains('eq-preset-warm'); i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    await _key(tester, LogicalKeyboardKey.enter);
    expect(_popover, findsNothing);
    expect(_onPresetField(), isTrue, reason: _focus());
  });
}
