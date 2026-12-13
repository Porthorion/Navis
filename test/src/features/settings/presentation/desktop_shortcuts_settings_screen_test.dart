import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/settings/presentation/desktop_shortcuts_settings_screen.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_theme.dart';

void main() {
  testWidgets('captured shortcut saves on Enter', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DesktopShortcutsSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopShortcut-openQuickSearch')),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(
      container.read(
        desktopShortcutBindingsProvider,
      )[DesktopCommandAction.openQuickSearch],
      const DesktopShortcutBinding(key: LogicalKeyboardKey.keyP, shift: true),
    );
  });

  testWidgets('captured shortcut cancels on Escape', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DesktopShortcutsSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final original = container.read(
      desktopShortcutBindingsProvider,
    )[DesktopCommandAction.openQuickSearch];

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopShortcut-openQuickSearch')),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(
      container.read(
        desktopShortcutBindingsProvider,
      )[DesktopCommandAction.openQuickSearch],
      original,
    );
  });

  testWidgets('at 2.0 text the key chip moves under its row, no overflow', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(320, 700));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const DesktopShortcutsSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chip = find.byKey(
      const ValueKey<String>('desktopShortcut-openQuickSearch'),
    );
    expect(
      tester.getTopLeft(chip).dy,
      greaterThan(tester.getBottomLeft(find.text('Quick Search')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  group('Reset to Defaults', () {
    Future<ProviderContainer> pumpWithRebind(WidgetTester tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DesktopShortcutsSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      container
          .read(desktopShortcutBindingsProvider.notifier)
          .setBinding(
            DesktopCommandAction.openQuickSearch,
            const DesktopShortcutBinding(key: LogicalKeyboardKey.keyP),
          );
      await tester.pump();
      return container;
    }

    Finder resetButton() => find.widgetWithText(
      FilledButton,
      lookupAppLocalizations(const Locale('en')).desktopShortcutsReset,
    );

    testWidgets('asks first, and cancel keeps the bindings', (tester) async {
      final container = await pumpWithRebind(tester);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byIcon(Icons.restore_rounded), findsNothing);

      await tester.scrollUntilVisible(
        resetButton(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(resetButton());
      await tester.pumpAndSettle();
      expect(find.text('Reset Shortcuts?'), findsOneWidget);
      // Nothing is reset before the answer.
      expect(
        container
            .read(
              desktopShortcutBindingsProvider,
            )[DesktopCommandAction.openQuickSearch]
            ?.key,
        LogicalKeyboardKey.keyP,
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        container
            .read(
              desktopShortcutBindingsProvider,
            )[DesktopCommandAction.openQuickSearch]
            ?.key,
        LogicalKeyboardKey.keyP,
      );
    });

    testWidgets('confirming restores the defaults', (tester) async {
      final container = await pumpWithRebind(tester);
      await tester.scrollUntilVisible(
        resetButton(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(resetButton());
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Reset to Defaults'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        container.read(
          desktopShortcutBindingsProvider,
        )[DesktopCommandAction.openQuickSearch],
        const DesktopShortcutBinding(key: LogicalKeyboardKey.keyF),
      );
    });
  });

  testWidgets('desktop shortcuts use a focused settings workspace', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1280, 800));
    final desktopContext = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: const Size(1280, 800),
      safePadding: EdgeInsets.zero,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: desktopContext,
            child: const DesktopShortcutsSettingsScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(find.text('Customizable'), findsOneWidget);
    expect(tester.getSize(find.byType(ListView)).width, 1040);
    await expectLater(
      find.byType(DesktopShortcutsSettingsScreen),
      matchesGoldenFile('goldens/desktop_shortcuts_workspace.png'),
    );
  });
}
