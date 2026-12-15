import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_scroll_provider.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

final _overrides = [
  pendingSetupHighlightsProvider.overrideWithValue(const <SetupHighlight>{}),
  pendingUnavailableCountProvider.overrideWith((ref) => Stream.value(0)),
  appSettingsProvider.overrideWithValue(
    const AsyncData(AppSettingsModel.defaults()),
  ),
];

Future<GoRouter> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool desktop = false,
  double textScale = 1,
  TextDirection? direction,
  List<Override> overrides = const <Override>[],
}) async {
  setAdaptiveTestViewport(tester, size);
  final router = GoRouter(
    routes: <RouteBase>[
      GoRoute(path: '/', builder: (_, _) => const SettingsScreen()),
      GoRoute(
        path: '/settings/:page',
        builder: (_, state) => Scaffold(
          body: Center(child: Text('PAGE ${state.uri}')),
          appBar: AppBar(),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [..._overrides, ...overrides],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) {
          var body = desktop
              ? AdaptiveContextScope(
                  adaptiveContext: resolveAdaptiveContext(
                    desktopRuntime: true,
                    viewportSize: size,
                    safePadding: EdgeInsets.zero,
                  ),
                  child: child!,
                )
              : child!;
          if (direction != null) {
            body = Directionality(textDirection: direction, child: body);
          }
          return textScale == 1
              ? body
              : MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(textScale)),
                  child: body,
                );
        },
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pumpAndSettle();
}

const _desktopSize = Size(1280, 800);

/// A result row with this title (the typed query also matches `find.text`).
Finder _result(String title) => find.descendant(
  of: find.byWidgetPredicate((w) => w is ListTile || w is DesktopListRow),
  matching: find.text(title),
);

void main() {
  testWidgets('typing shows matching rows with a live count', (tester) async {
    await _pump(tester);
    await _type(tester, 'loudness');
    expect(
      find.text(_l10n.playbackSettingsReplayGainModeLabel),
      findsOneWidget,
    );
    expect(find.text(_l10n.settingsSearchResultCount(1)), findsOneWidget);
    // The group headings are replaced by the results.
    expect(find.text(_l10n.settingsServerTitle), findsNothing);
    await _type(tester, 'play');
    expect(find.text(_l10n.settingsSearchResultCount(1)), findsNothing);
  });

  testWidgets('a result opens its page on focus and back keeps the query', (
    tester,
  ) async {
    await _pump(tester);
    await _type(tester, 'loudness');
    await tester.tap(find.text(_l10n.playbackSettingsReplayGainModeLabel));
    await tester.pumpAndSettle();
    expect(find.textContaining('focus=replayGain'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.text(_l10n.playbackSettingsReplayGainModeLabel),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'loudness',
    );
  });

  testWidgets('Show All Settings clears the query', (tester) async {
    await _pump(tester);
    await _type(tester, 'zzqxj');
    expect(
      find.text(_l10n.settingsSearchNoResultsTitle('zzqxj')),
      findsOneWidget,
    );
    await tester.tap(find.text(_l10n.settingsSearchShowAll));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.settingsSearchNoResultsSubtitle), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text(_l10n.settingsServerTitle), findsWidgets);
  });

  testWidgets('portrait phone: field below the list, above the keyboard', (
    tester,
  ) async {
    await _pump(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await _type(tester, 'loud');
    final field = tester.getRect(find.byType(ListFilterField));
    final row = tester.getRect(
      find.text(_l10n.playbackSettingsReplayGainModeLabel),
    );
    expect(field.top, greaterThan(row.bottom));
    expect(field.bottom, lessThanOrEqualTo(844 - 300));
  });

  for (final (name, size, desktop) in <(String, Size, bool)>[
    ('phone landscape', const Size(844, 390), false),
    ('tablet', const Size(800, 1200), false),
    ('desktop', const Size(1280, 800), true),
  ]) {
    testWidgets('$name: field above the results', (tester) async {
      await _pump(tester, size: size, desktop: desktop);
      await _type(tester, 'loud');
      final field = tester.getRect(find.byType(ListFilterField));
      final row = tester.getRect(
        find.text(_l10n.playbackSettingsReplayGainModeLabel),
      );
      expect(field.bottom, lessThan(row.top));
    });
  }

  testWidgets('search results are announced and exposed as buttons', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    await _type(tester, 'loudness');
    expect(
      find.bySemanticsLabel(
        '${_l10n.playbackSettingsReplayGainModeLabel}, '
        '${_l10n.settingsPlaybackTitle} › ${_l10n.playbackSettingsVolumeSectionTitle}, '
        '${_l10n.playbackSettingsReplayGainModeSmart}',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(_l10n.settingsSearchResultCount(1)),
      findsOneWidget,
    );
    await _type(tester, 'zzqxj');
    expect(
      find.bySemanticsLabel(_l10n.settingsSearchNoResultsTitle('zzqxj')),
      findsOneWidget,
    );
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  group('result rows (SS1 P4a)', () {
    final replayTitle = _l10n.playbackSettingsReplayGainModeLabel;
    final current = _l10n.playbackSettingsReplayGainModeSmart;

    Finder row(String title) =>
        find.ancestor(of: find.text(title), matching: find.byType(ListTile));

    testWidgets('one semantics node per result: label, hint, count', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      await _type(tester, 'loudness');
      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp('^${RegExp.escape(replayTitle)}, ')),
      );
      expect(node.hint, _l10n.settingsSearchOpensHint);
      expect(node.label, endsWith(', $current'));
      expect(
        tester.getSemantics(
          find.bySemanticsLabel(_l10n.settingsSearchResultCount(1)),
        ),
        matchesSemantics(
          label: _l10n.settingsSearchResultCount(1),
          isLiveRegion: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('an AppSettings row shows its value right-aligned', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'loudness');
      final value = find.descendant(
        of: row(replayTitle),
        matching: find.text(current),
      );
      expect(value, findsOneWidget);
      final tile = tester.getRect(row(replayTitle));
      final v = tester.getRect(value);
      final chevron = tester.getRect(
        find.descendant(
          of: row(replayTitle),
          matching: find.byIcon(Icons.chevron_right),
        ),
      );
      expect(v.right, lessThanOrEqualTo(chevron.left));
      expect(v.center.dx, greaterThan(tile.center.dx));
    });

    testWidgets('a generated entry has no value', (tester) async {
      await _pump(tester, size: _desktopSize, desktop: true);
      await _type(tester, _l10n.settingsDesktopShortcutsTitle);
      expect(find.text(_l10n.settingsSearchValueOn), findsNothing);
      expect(find.text(_l10n.settingsSearchValueOff), findsNothing);
    });

    testWidgets('the leading category icon is gone', (tester) async {
      await _pump(tester);
      await _type(tester, 'loudness');
      expect(tester.widget<ListTile>(row(replayTitle)).leading, isNull);
    });

    testWidgets('the whole row, trailing included, is a 48 dp target', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'loudness');
      expect(tester.getSize(row(replayTitle)).height, greaterThanOrEqualTo(48));
      await tester.tap(
        find.descendant(
          of: row(replayTitle),
          matching: find.byIcon(Icons.chevron_right),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('focus=replayGain'), findsOneWidget);
    });

    testWidgets('a concept hit bolds the typed words in the why-line', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'songs too quiet');
      final why = find.byWidgetPredicate(
        (w) =>
            w is RichText &&
            w.text.toPlainText() == _l10n.settingsSearchMatched('quiet'),
      );
      expect(why, findsOneWidget);
      final bold = <String>[];
      tester.widget<RichText>(why).text.visitChildren((span) {
        if (span is TextSpan &&
            (span.style?.fontWeight?.value ?? 0) >= 600 &&
            span.text != null) {
          bold.add(span.text!);
        }
        return true;
      });
      expect(bold.join(), 'quiet');
    });

    testWidgets('at 200 percent text the value moves into the subtitle', (
      tester,
    ) async {
      await _pump(tester, textScale: 2);
      await _type(tester, 'loudness');
      expect(find.text(current), findsNothing);
      expect(find.textContaining(' · $current'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long breadcrumb keeps its first and last level at 320', (
      tester,
    ) async {
      await _pump(tester, size: const Size(320, 640), textScale: 2);
      await _type(tester, SettingsSearchItem.themeMode.strings(_l10n).title);
      final crumbs = SettingsSearchItem.themeMode.path(_l10n).split(' › ');
      final first = crumbs.first;
      final last = crumbs.last;
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .where((t) => t.contains('…'));
      expect(texts, isNotEmpty);
      expect(texts.first, startsWith(first));
      expect(texts.first, contains(last));
      expect(tester.takeException(), isNull);
    });

    testWidgets('right-to-left puts the value and chevron on the left', (
      tester,
    ) async {
      await _pump(tester, direction: TextDirection.rtl);
      await _type(tester, 'loudness');
      final tile = tester.getRect(row(replayTitle));
      final value = tester.getRect(
        find.descendant(of: row(replayTitle), matching: find.text(current)),
      );
      expect(value.center.dx, lessThan(tile.center.dx));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('field and results survive 200 percent text', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _type(tester, 'loudness');
    expect(tester.takeException(), isNull);
    await _type(tester, 'zzqxj');
    expect(tester.takeException(), isNull);
  });

  group('platform gating', () {
    testWidgets('desktop lists Desktop rows and no Haptics rows', (
      tester,
    ) async {
      await _pump(tester, size: _desktopSize, desktop: true);
      await _type(tester, _l10n.desktopMiniPlayerTitle);
      expect(_result(_l10n.desktopMiniPlayerTitle), findsWidgets);
      await _type(tester, _l10n.hapticsPlayerGesturesTitle);
      expect(_result(_l10n.hapticsPlayerGesturesTitle), findsNothing);
      await _type(tester, _l10n.settingsDesktopShortcutsTitle);
      expect(_result(_l10n.settingsDesktopShortcutsTitle), findsWidgets);
    });

    testWidgets('phone lists Haptics rows and no Desktop or Shortcuts rows', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, _l10n.hapticsPlayerGesturesTitle);
      expect(_result(_l10n.hapticsPlayerGesturesTitle), findsWidgets);
      await _type(tester, _l10n.desktopMiniPlayerTitle);
      expect(_result(_l10n.desktopMiniPlayerTitle), findsNothing);
      await _type(tester, _l10n.settingsDesktopShortcutsTitle);
      expect(_result(_l10n.settingsDesktopShortcutsTitle), findsNothing);
    });

    for (final (supported, capabilities) in <(bool, EqCapabilities)>[
      (true, EqCapabilities.available),
      (false, EqCapabilities.unavailable),
    ]) {
      testWidgets('Equalizer category is ${supported ? 'listed' : 'absent'} '
          'when ${supported ? '' : 'un'}supported', (tester) async {
        await _pump(
          tester,
          overrides: [eqCapabilitiesProvider.overrideWithValue(capabilities)],
        );
        await _type(tester, _l10n.eqTitle);
        expect(_result(_l10n.eqTitle), supported ? findsWidgets : findsNothing);
      });
    }
  });

  group('keyboard and tab', () {
    String query(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    testWidgets('desktop Enter opens the first result', (tester) async {
      await _pump(tester, size: _desktopSize, desktop: true);
      await _type(tester, 'loudness');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('focus=replayGain'), findsOneWidget);
    });

    testWidgets('a sheet-option result keeps its option on the pane route', (
      tester,
    ) async {
      await _pump(tester, size: _desktopSize, desktop: true);
      await _type(tester, _l10n.playbackSettingsReplayGainModeTrack);
      await tester.tap(_result(_l10n.playbackSettingsReplayGainModeLabel));
      await tester.pumpAndSettle();
      expect(find.textContaining('focus=replayGain'), findsOneWidget);
      expect(
        find.textContaining(
          'opt=${Uri.encodeQueryComponent(_l10n.playbackSettingsReplayGainModeTrack)}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('desktop Esc clears the query', (tester) async {
      await _pump(tester, size: _desktopSize, desktop: true);
      await _type(tester, 'loudness');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(query(tester), isEmpty);
      expect(find.text(_l10n.settingsServerTitle), findsWidgets);
    });

    testWidgets('re-selecting the Settings tab clears the query', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'loudness');
      ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)))
          .read(settingsScrollToTopRequestProvider.notifier)
          .request();
      await tester.pumpAndSettle();
      expect(query(tester), isEmpty);
    });
  });

  group('SettingsSearchTarget', () {
    Future<ScrollController> pumpList(
      WidgetTester tester, {
      SettingsSearchItem? focus,
      bool reduceMotion = false,
      bool show = true,
      ScrollController? scroll,
    }) async {
      final controller = scroll ?? ScrollController();
      if (scroll == null) addTearDown(controller.dispose);
      setAdaptiveTestViewport(tester, const Size(400, 600));
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(400, 600),
              disableAnimations: reduceMotion,
            ),
            child: SettingsFocusScope(
              focus: focus,
              child: ListView(
                controller: controller,
                scrollCacheExtent: const ScrollCacheExtent.pixels(20000),
                children: <Widget>[
                  for (var i = 0; i < 40; i++)
                    SizedBox(height: 80, child: Text('row $i')),
                  if (show)
                    const SettingsSearchTarget(
                      item: SettingsSearchItem.replayGain,
                      child: SizedBox(height: 80, child: Text('target')),
                    ),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      );
      return controller;
    }

    testWidgets('scrolls its row into view and fades the tint', (tester) async {
      final c = await pumpList(tester, focus: SettingsSearchItem.replayGain);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(c.offset, greaterThan(2000));
      expect(tester.getTopLeft(find.text('target')).dy, lessThan(60));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('unknown or missing focus stays at the top', (tester) async {
      final c = await pumpList(tester);
      await tester.pumpAndSettle();
      expect(c.offset, 0);
    });

    testWidgets('reduce motion jumps without animating', (tester) async {
      final c = await pumpList(
        tester,
        focus: SettingsSearchItem.replayGain,
        reduceMotion: true,
      );
      await tester.pump();
      await tester.pump();
      expect(c.offset, greaterThan(2000));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a re-mounted row does not scroll again', (tester) async {
      final c = await pumpList(tester, focus: SettingsSearchItem.replayGain);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 3));
      c.jumpTo(0);
      // Same scope: the target is removed and mounted again.
      await pumpList(
        tester,
        focus: SettingsSearchItem.replayGain,
        show: false,
        scroll: c,
      );
      await tester.pump();
      await pumpList(tester, focus: SettingsSearchItem.replayGain, scroll: c);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(c.offset, 0);
    });
  });
}
