import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_scroll_provider.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart'
    show downloadsInFilesAppProvider;
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_eq_controller.dart';
import '../../../../helpers/offline_glyph_harness.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

final _fakeEq = equalizerProvider.overrideWith(FakeEqController.new);

final _baseOverrides = [
  pendingSetupHighlightsProvider.overrideWithValue(const <SetupHighlight>{}),
  pendingUnavailableCountProvider.overrideWith((ref) => Stream.value(0)),
  appSettingsProvider.overrideWithValue(
    const AsyncData(AppSettingsModel.defaults()),
  ),
];

final _overrides = [_fakeEq, ..._baseOverrides];

Future<GoRouter> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool desktop = false,
  double textScale = 1,
  TextDirection? direction,
  bool dark = false,
  List<Override> overrides = const <Override>[],
  // Replaces the default fake EQ controller.
  Override? eq,
  bool glyphScope = false,
}) async {
  setAdaptiveTestViewport(tester, size);
  debugDesktopRuntimeOverride = desktop;
  addTearDown(() => debugDesktopRuntimeOverride = null);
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
      overrides: [eq ?? _fakeEq, ..._baseOverrides, ...overrides],
      child: MaterialApp.router(
        routerConfig: router,
        theme: dark ? ThemeData.dark() : null,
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
          if (glyphScope) body = OfflineGlyphScopeHost(child: body);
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

/// Whether [inner] is [outer] or sits under it.
bool _contains(Element outer, Element inner) {
  var found = false;
  inner.visitAncestorElements((a) {
    if (identical(a, outer)) found = true;
    return !found;
  });
  return found || identical(outer, inner);
}

void main() {
  for (final (name, size) in <(String, Size)>[
    ('portrait phone', const Size(390, 844)),
    ('landscape phone', const Size(844, 390)),
    ('tablet', const Size(820, 1180)),
  ])
    for (final dir in TextDirection.values)
      testWidgets(
        'offline glyph never moves the Settings title ($name, $dir)',
        (tester) async {
          await _pump(
            tester,
            size: size,
            direction: dir,
            overrides: offlineGlyphOverrides,
            glyphScope: true,
          );
          await expectOfflineGlyphMovesNothing(
            tester,
            title: find.text(_l10n.settingsTitle),
          );
        },
      );

  testWidgets('typing shows matching rows with a live count', (tester) async {
    await _pump(tester);
    await _type(tester, 'consistent');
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
    await _type(tester, 'consistent');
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
      'consistent',
    );
  });

  group('empty and none states (SS1 P4b)', () {
    String query(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;
    final suggestions = _l10n.settingsSearchSuggestions.split('|');
    final noneSuggestions = _l10n.settingsSearchNoneSuggestions.split('|');

    testWidgets('a stop-word-only query shows 6 suggestion chips', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'how do i');
      expect(find.text(_l10n.settingsSearchTryTitle), findsOneWidget);
      expect(suggestions, hasLength(6));
      for (final s in suggestions) {
        expect(find.widgetWithText(ActionChip, s), findsOneWidget);
      }
      // It is not the none state: no quoted query, no subtitle.
      expect(find.textContaining('Nothing Matches'), findsNothing);
      expect(find.text(_l10n.settingsServerTitle), findsNothing);
    });

    testWidgets('tapping a chip fills the query and shows its results', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'how do i');
      await tester.tap(find.widgetWithText(ActionChip, suggestions[2]));
      await tester.pumpAndSettle();
      expect(query(tester), suggestions[2]);
      expect(find.text(_l10n.settingsSearchTryTitle), findsNothing);
      expect(find.byType(ListTile), findsWidgets);
    });

    testWidgets('every suggestion finds a setting', (tester) async {
      await _pump(tester);
      final empty = <String>[];
      for (final s in [...suggestions, ...noneSuggestions]) {
        await _type(tester, s);
        if (find.byType(ListTile).evaluate().isEmpty) empty.add(s);
      }
      expect(empty, isEmpty);
    });

    testWidgets('no match: plain line, hint and 2 chips, no Show All', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'zzqxj');
      expect(
        find.text(_l10n.settingsSearchNoResultsTitle('zzqxj')),
        findsOneWidget,
      );
      expect(find.text('Nothing Matches “zzqxj”'), findsOneWidget);
      expect(
        find.text('Try describing what you want to change.'),
        findsOneWidget,
      );
      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.text('Show All Settings'), findsNothing);
      await tester.tap(find.widgetWithText(ActionChip, noneSuggestions[0]));
      await tester.pumpAndSettle();
      expect(query(tester), noneSuggestions[0]);
      expect(find.byType(ListTile), findsWidgets);
    });

    testWidgets('chips are at least 48 dp and centred at 390 and 320', (
      tester,
    ) async {
      for (final width in <double>[390, 320]) {
        await _pump(tester, size: Size(width, 844));
        await _type(tester, 'how do i');
        for (final chip in tester.widgetList<ActionChip>(
          find.byType(ActionChip),
        )) {
          final r = tester.getRect(find.byWidget(chip));
          expect(r.height, greaterThanOrEqualTo(48));
        }
        // Centred rows: the chips' extent is symmetric about the screen.
        var left = double.infinity;
        var right = 0.0;
        for (final e in find.byType(ActionChip).evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          left = r.left < left ? r.left : left;
          right = r.right > right ? r.right : right;
        }
        expect(left, greaterThanOrEqualTo(0));
        expect(right, lessThanOrEqualTo(width));
        expect(left + right, closeTo(width, 40), reason: 'width $width');
      }
    });
  });

  testWidgets('portrait phone: field below the list, above the keyboard', (
    tester,
  ) async {
    await _pump(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await _type(tester, 'consistent');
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
      await _type(tester, 'consistent');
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
    await _type(tester, 'normalize');
    expect(
      find.bySemanticsLabel(
        '${_l10n.playbackSettingsReplayGainModeLabel}, '
        '${_l10n.settingsPlaybackTitle} › ${_l10n.playbackSettingsVolumeSectionTitle}, '
        '${_l10n.settingsSearchMatched('normalize')}, '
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
      await _type(tester, 'consistent');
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
      await _type(tester, 'consistent');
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
          matching: find.byIcon(Icons.list),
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
      await _type(tester, 'consistent');
      expect(tester.widget<ListTile>(row(replayTitle)).leading, isNull);
    });

    testWidgets('the whole row, trailing included, is a 48 dp target', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'consistent');
      expect(tester.getSize(row(replayTitle)).height, greaterThanOrEqualTo(48));
      await tester.tap(
        find.descendant(
          of: row(replayTitle),
          matching: find.byIcon(Icons.list),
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
      expect(why, findsWidgets);
      final bold = <String>[];
      tester.widgetList<RichText>(why).first.text.visitChildren((span) {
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
      await _type(tester, 'normalize');
      // The value is in the subtitle (on the path line, or wrapped below it),
      // never in the trailing slot: exactly one text carries it.
      expect(find.textContaining(current), findsOneWidget);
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

    testWidgets('a two-level path never cuts the value at 320, text 2.0', (
      tester,
    ) async {
      await _pump(tester, size: const Size(320, 640), textScale: 2);
      await _type(tester, 'consistent');
      final value = find.descendant(
        of: row(replayTitle),
        matching: find.textContaining(current),
      );
      expect(value, findsOneWidget);
      final render = tester.renderObject<RenderParagraph>(value);
      expect(render.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a cast-locked ReplayGain row shows no value', (tester) async {
      await _pump(
        tester,
        overrides: [
          castFeatureUnavailableProvider(CastFeature.replayGain)
              .overrideWithValue(true),
        ],
      );
      await _type(tester, 'consistent');
      expect(row(replayTitle), findsOneWidget);
      expect(find.text(current), findsNothing);
    });

    testWidgets('right-to-left puts the value and chevron on the left', (
      tester,
    ) async {
      await _pump(tester, direction: TextDirection.rtl);
      await _type(tester, 'consistent');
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
    await _type(tester, 'consistent');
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

  group('list icon, keys and why-line (SS1 P4b)', () {
    Finder row(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byWidgetPredicate(
        (w) => w is ListTile || w is DesktopListRow,
      ),
    );

    testWidgets('a choice row shows the list icon, a link keeps the chevron', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'consistent');
      final choice = row(_l10n.playbackSettingsReplayGainModeLabel);
      expect(
        find.descendant(of: choice, matching: find.byIcon(Icons.list)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: choice, matching: find.byIcon(Icons.chevron_right)),
        findsNothing,
      );
      // A category opens a page, not a list.
      await _type(tester, _l10n.settingsPlaybackTitle);
      final category = row(_l10n.settingsPlaybackTitle).first;
      expect(
        find.descendant(of: category, matching: find.byIcon(Icons.list)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: category,
          matching: find.byIcon(Icons.chevron_right),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an option hit shows the list icon', (tester) async {
      await _pump(tester);
      await _type(tester, _l10n.playbackSettingsReplayGainModeTrack);
      expect(
        find.descendant(
          of: row(_l10n.playbackSettingsReplayGainModeLabel),
          matching: find.byIcon(Icons.list),
        ),
        findsOneWidget,
      );
    });

    testWidgets('songs too quiet: the why-line quotes the typed words', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'songs too quiet');
      expect(
        find.textContaining(
          _l10n.settingsSearchMatched('quiet'),
          findRichText: true,
        ),
        findsWidgets,
      );
    });

    testWidgets('the Wi-Fi and cellular Max Bitrate results differ by path', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'max bitrate');
      expect(
        find.textContaining(_l10n.playbackSettingsWifiSectionTitle),
        findsOneWidget,
      );
      expect(
        find.textContaining(_l10n.playbackSettingsCellularSectionTitle),
        findsOneWidget,
      );
    });

    testWidgets('tablet: Enter opens the first result', (tester) async {
      await _pump(tester, size: const Size(800, 1200));
      await _type(tester, 'consistent');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('focus=replayGain'), findsOneWidget);
    });

    for (final (name, size, desktop) in <(String, Size, bool)>[
      ('phone', const Size(390, 844), false),
      ('desktop', const Size(1280, 800), true),
    ]) {
      testWidgets('$name: Down moves focus from the field to the first '
          'result', (tester) async {
        await _pump(tester, size: size, desktop: desktop);
        await _type(tester, 'consistent');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final focus = FocusManager.instance.primaryFocus!.context! as Element;
        final first = row(_l10n.playbackSettingsReplayGainModeLabel).first;
        // The focused node sits inside the first result row.
        expect(_contains(first.evaluate().first, focus), isTrue);
      });
    }
  });

  group('goldens (SS1 P4b)', () {
    Future<void> shot(
      WidgetTester tester,
      String name, {
      required String query,
      Size size = const Size(390, 844),
      bool desktop = false,
      bool dark = false,
      double textScale = 1,
    }) async {
      await _pump(
        tester,
        size: size,
        desktop: desktop,
        dark: dark,
        textScale: textScale,
      );
      await _type(tester, query);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/settings_search_$name.png'),
      );
    }

    for (final dark in [false, true]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('F1 390 $mode', (tester) async {
        await shot(tester, 'f1_390_$mode', query: 'crossfade', dark: dark);
      });
      testWidgets('F1 1280 $mode', (tester) async {
        await shot(
          tester,
          'f1_1280_$mode',
          query: 'crossfade',
          size: _desktopSize,
          desktop: true,
          dark: dark,
        );
      });
    }
    testWidgets('F1 320', (tester) async {
      await shot(
        tester,
        'f1_320',
        query: 'crossfade',
        size: const Size(320, 640),
      );
    });
    testWidgets('F1 390 text 2.0', (tester) async {
      await shot(tester, 'f1_390_text2', query: 'crossfade', textScale: 2);
    });
    testWidgets('empty 390', (tester) async {
      await shot(tester, 'empty_390', query: 'how do i', dark: true);
    });
    testWidgets('none 390', (tester) async {
      await shot(tester, 'none_390', query: 'wallpaper', dark: true);
    });
  });

  group('keyboard and tab', () {
    String query(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    testWidgets('desktop Enter opens the first result', (tester) async {
      await _pump(tester, size: _desktopSize, desktop: true);
      await _type(tester, 'consistent');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('focus=replayGain'), findsOneWidget);
    });

    testWidgets('a sheet-option result keeps its option on the pane route', (
      tester,
    ) async {
      // Tall: "Track" also matches rows above ReplayGain (P5b Downloads rows).
      await _pump(tester, size: const Size(1280, 1400), desktop: true);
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
      await _type(tester, 'consistent');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(query(tester), isEmpty);
      expect(find.text(_l10n.settingsServerTitle), findsWidgets);
    });

    testWidgets('re-selecting the Settings tab clears the query', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'consistent');
      ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)))
          .read(settingsScrollToTopRequestProvider.notifier)
          .request();
      await tester.pumpAndSettle();
      expect(query(tester), isEmpty);
    });
  });

  group('screen wiring of the index inputs (SS1 P5b)', () {
    final saved = EqPreset(
      id: 'saved:zzyx',
      name: 'Zzyx Headphones',
      configuration: EqConfiguration.flat(),
    );

    testWidgets('saved EQ presets from the controller are searchable', (
      tester,
    ) async {
      await _pump(
        tester,
        overrides: [
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
        ],
        eq: equalizerProvider.overrideWith(
          () => FakeEqController(
            initial: EqState(
              configuration: EqConfiguration.flat(),
              presets: [saved],
            ),
          ),
        ),
      );
      await _type(tester, 'zzyx');
      expect(_result(saved.name), findsOneWidget);
    });

    testWidgets('on iOS the Files-app page has no folder-row results', (
      tester,
    ) async {
      await _pump(
        tester,
        overrides: [downloadsInFilesAppProvider.overrideWithValue(true)],
      );
      await _type(tester, _l10n.downloadsRescanTitle);
      expect(_result(_l10n.downloadsRescanTitle), findsNothing);
    });

    testWidgets('elsewhere the folder rows are results', (tester) async {
      await _pump(tester);
      await _type(tester, _l10n.downloadsRescanTitle);
      expect(_result(_l10n.downloadsRescanTitle), findsOneWidget);
    });

    testWidgets('searching never starts the EQ controller where the '
        'Equalizer page is not listed', (tester) async {
      var builds = 0;
      await _pump(
        tester,
        overrides: [
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.unavailable),
        ],
        eq: equalizerProvider.overrideWith(() => _CountingEq(() => builds++)),
      );
      await _type(tester, 'zzyx');
      await _type(tester, 'download');
      expect(builds, 0);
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

/// An EQ controller that counts how often it is built.
class _CountingEq extends FakeEqController {
  _CountingEq(this.onBuild);

  final void Function() onBuild;

  @override
  Future<EqState> build() {
    onBuild();
    return super.build();
  }
}
