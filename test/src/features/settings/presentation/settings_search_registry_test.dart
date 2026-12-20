import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/app_routes.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

SettingsSearchEntry _category(SettingsPage page) => SettingsSearchEntry(
  title: settingsPageTitle(page, _l10n),
  icon: Icons.circle,
  page: page,
);

/// A page with one [SettingsSearchTarget] per [mounted] item, opened on
/// [focus] (and [opt]); each target is keyed by its item (and its own opt).
Widget _page({
  required SettingsSearchItem? focus,
  String? opt,
  required List<(SettingsSearchItem, String?)> mounted,
  Set<SettingsSearchItem> choosing = const <SettingsSearchItem>{},
  bool reduceMotion = false,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
    child: child!,
  ),
  localizationsDelegates: navisLocalizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: SettingsFocusScope(
      focus: focus,
      opt: opt,
      child: ListView(
        children: [
          for (final (item, itemOpt) in mounted)
            SettingsSearchTarget(
              key: ValueKey('${item.name}/$itemOpt'),
              item: item,
              opt: itemOpt,
              chooses: choosing.contains(item)
                  ? (opt) => opt == 'Album' ? 'Album' : null
                  : null,
              child: ListTile(title: Text('${item.name}/$itemOpt')),
            ),
        ],
      ),
    ),
  ),
);

bool _lit(WidgetTester tester, SettingsSearchItem item, [String? opt]) {
  final target = find.byKey(ValueKey('${item.name}/$opt'));
  final box = tester.widget<AnimatedContainer>(
    find.descendant(of: target, matching: find.byType(AnimatedContainer)),
  );
  return (box.foregroundDecoration! as BoxDecoration).border != null &&
      ((box.foregroundDecoration! as BoxDecoration).border!
                  as BorderDirectional)
              .start
              .color !=
          Colors.transparent;
}

void main() {
  group('registry', () {
    test(
      'parent chains are acyclic and parents and gates share the category',
      () {
        for (final item in SettingsSearchItem.values) {
          final seen = <SettingsSearchItem>{item};
          for (var p = item.parent ?? item.gate; p != null; p = p.parent) {
            expect(seen.add(p), isTrue, reason: '${item.name} has a cycle');
          }
          if (item.parent case final parent?) {
            expect(
              parent.category,
              item.category,
              reason: '${item.name} parent',
            );
          }
          if (item.gate case final gate?) {
            expect(gate.page, item.page, reason: '${item.name} gate');
            expect(gate.appearancePage, item.appearancePage);
          }
        }
      },
    );

    test('a gate never gates itself through its own chain', () {
      for (final item in SettingsSearchItem.values) {
        var gate = item.gate;
        var steps = 0;
        while (gate != null) {
          expect(gate, isNot(item), reason: item.name);
          gate = gate.gate;
          expect(++steps, lessThan(10), reason: item.name);
        }
      }
    });

    test('titles reuse the row keys, the path the page titles', () {
      expect(
        SettingsSearchItem.likedQueue.strings(_l10n).title,
        _l10n.playbackSettingsLikedQueueTitle,
      );
      expect(
        SettingsSearchItem.crossfadeEnable.strings(_l10n).title,
        _l10n.playbackSettingsCrossfadeEnableTitle,
      );
      expect(SettingsSearchItem.replayGain.path(_l10n), 'Playback › Volume');
      expect(
        SettingsSearchItem.themeMode.path(_l10n),
        'Appearance › Colors › ${_l10n.appearanceSectionTheme}',
      );
      expect(
        SettingsSearchItem.nowPlayingLayout.path(_l10n),
        'Appearance › Layout',
      );
      // Children are listed under their parent.
      expect(
        SettingsSearchItem.likedQueue.path(_l10n),
        'Playback › ${_l10n.playbackSettingsQueueSectionTitle}',
      );
      expect(
        SettingsSearchItem.shortcutPlayPause.path(_l10n),
        'Desktop › ${_l10n.settingsDesktopShortcutsTitle}',
      );
    });

    test('settingsFocus round-trips opt and omits it when absent', () {
      final withOpt = Uri.parse(
        AppRoutes.settingsFocus(SettingsSearchItem.replayGain, opt: 'a b&c'),
      );
      expect(withOpt.path, SettingsSearchItem.replayGain.location);
      expect(
        withOpt.queryParameters[AppRoutes.settingsFocusParam],
        'replayGain',
      );
      expect(withOpt.queryParameters[AppRoutes.settingsOptParam], 'a b&c');
      final plain = Uri.parse(
        AppRoutes.settingsFocus(SettingsSearchItem.replayGain),
      );
      expect(plain.queryParameters.keys, [AppRoutes.settingsFocusParam]);
    });
  });

  group('index', () {
    final playback = _category(SettingsPage.playback);
    final desktopCategory = _category(SettingsPage.desktop);
    final appearance = _category(SettingsPage.appearance);

    test('is built once per locale, flags and categories', () {
      final a = settingsSearchEntries([playback], _l10n);
      expect(identical(a, settingsSearchEntries([playback], _l10n)), isTrue);
      expect(
        identical(a, settingsSearchEntries([playback], _l10n, desktop: true)),
        isFalse,
      );
    });

    test('lists only rows of a listed category (casting-blocked EQ)', () {
      // A disabled category is not passed in, so none of its rows are listed.
      final items = settingsSearchEntries([
        playback,
      ], _l10n).map((e) => e.item).whereType<SettingsSearchItem>();
      expect(items, isNotEmpty);
      expect(items.every((i) => i.category == SettingsPage.playback), isTrue);
      expect(
        settingsSearchEntries([
          desktopCategory,
        ], _l10n).any((e) => e.item?.page == SettingsPage.playback),
        isFalse,
      );
    });

    test('platform-hidden rows are never listed', () {
      Set<SettingsSearchItem?> items({
        required bool touchDock,
        required bool desktop,
        bool? phoneNav,
        bool? playerMerge,
        bool? capsuleNav,
      }) => settingsSearchEntries(
        [appearance],
        _l10n,
        touchDock: touchDock,
        phoneNav: phoneNav ?? touchDock,
        playerMerge: playerMerge ?? phoneNav ?? touchDock,
        capsuleNav: capsuleNav ?? phoneNav ?? touchDock,
        desktop: desktop,
      ).map((e) => e.item).toSet();
      final phone = items(touchDock: true, desktop: false);
      expect(phone, contains(SettingsSearchItem.miniPlayerStyle));
      expect(phone, contains(SettingsSearchItem.navBarStyle));
      expect(phone, contains(SettingsSearchItem.navHideOnScroll));
      expect(phone, contains(SettingsSearchItem.playerSeparation));
      expect(
        items(touchDock: true, desktop: false, playerMerge: false),
        isNot(contains(SettingsSearchItem.playerSeparation)),
      );
      expect(phone, contains(SettingsSearchItem.floatingNavLabels));
      expect(
        items(touchDock: true, desktop: false, capsuleNav: false),
        isNot(contains(SettingsSearchItem.floatingNavLabels)),
      );
      expect(phone, isNot(contains(SettingsSearchItem.lyricsModeStyle)));
      final desktop = items(touchDock: false, desktop: true);
      expect(desktop, isNot(contains(SettingsSearchItem.miniPlayerStyle)));
      expect(desktop, isNot(contains(SettingsSearchItem.navBarStyle)));
      expect(desktop, isNot(contains(SettingsSearchItem.navHideOnScroll)));
      expect(desktop, isNot(contains(SettingsSearchItem.playerSeparation)));
      expect(desktop, isNot(contains(SettingsSearchItem.floatingNavLabels)));
      // Bottom-nav tablets show Mini Player Style but not the phone nav rows.
      final tablet = items(touchDock: true, phoneNav: false, desktop: false);
      expect(tablet, contains(SettingsSearchItem.miniPlayerStyle));
      expect(tablet, isNot(contains(SettingsSearchItem.navBarStyle)));
      expect(desktop, isNot(contains(SettingsSearchItem.nowPlayingTitleAlign)));
      for (final item in [
        SettingsSearchItem.nowPlayingFullCover,
        SettingsSearchItem.nowPlayingCardEffect,
        SettingsSearchItem.nowPlayingPushStatusBar,
      ]) {
        expect(desktop, isNot(contains(item)));
        expect(tablet, contains(item));
      }
      expect(desktop, contains(SettingsSearchItem.lyricsModeStyle));
    });

    test('cast entries are listed only while casting is enabled', () {
      const cast = {
        SettingsSearchItem.castDevices,
        SettingsSearchItem.castGapless,
        SettingsSearchItem.castVolumeStep,
        SettingsSearchItem.castStreamMode,
        SettingsSearchItem.castApiKey,
        SettingsSearchItem.castCompatibility,
        SettingsSearchItem.castAudioProcessing,
      };
      Set<SettingsSearchItem?> items({required bool casting}) =>
          settingsSearchEntries(
            [playback],
            _l10n,
            casting: casting,
          ).map((e) => e.item).toSet();
      expect(items(casting: false).intersection(cast), isEmpty);
      expect(items(casting: true).containsAll(cast), isTrue);
    });

    test('a gated child is its own entry under its parent section', () {
      final entry = settingsSearchEntries([
        playback,
      ], _l10n).firstWhere((e) => e.item == SettingsSearchItem.likedQueue);
      expect(entry.title, _l10n.playbackSettingsLikedQueueTitle);
      expect(entry.helper, _l10n.playbackSettingsLikedQueueSubtitle);
    });
  });

  group('landing', () {
    testWidgets('a gated row lands on its gate and says why', (tester) async {
      await tester.pumpWidget(
        _page(
          focus: SettingsSearchItem.crossfadeMode,
          mounted: [
            (SettingsSearchItem.transitions, null),
            (SettingsSearchItem.crossfadeEnable, null),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_lit(tester, SettingsSearchItem.crossfadeEnable), isTrue);
      expect(_lit(tester, SettingsSearchItem.transitions), isFalse);
      expect(
        find.text(
          _l10n.settingsSearchGateHint(
            _l10n.playbackSettingsCrossfadeEnableTitle,
            _l10n.playbackSettingsCrossfadeTypeLabel,
          ),
        ),
        findsOneWidget,
      );
      // The hint fades with the 2.5 s tint.
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Turn on'), findsNothing);
      expect(_lit(tester, SettingsSearchItem.crossfadeEnable), isFalse);
    });

    testWidgets('nested gates walk the chain, then the parent section', (
      tester,
    ) async {
      // Liked Queue -> Album Queue (gate) -> Queue (parent section).
      await tester.pumpWidget(
        _page(
          focus: SettingsSearchItem.likedQueue,
          mounted: [(SettingsSearchItem.queue, null)],
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(_lit(tester, SettingsSearchItem.queue), isTrue);
      // The section is not a gate: no "turn on" hint.
      expect(find.textContaining('Turn on'), findsNothing);
    });

    group('sheet options and device options (SS1 P3)', () {
      Future<void> settle(WidgetTester tester) async {
        await tester.pump();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      final hint = _l10n.settingsSearchChooseHint('Album');

      testWidgets('an option of a mounted row lights the row, with a choose '
          'hint, and ends with the tint', (tester) async {
        const x = SettingsSearchItem.replayGain;
        await tester.pumpWidget(
          _page(focus: x, opt: 'Album', mounted: [(x, null)], choosing: {x}),
        );
        await settle(tester);
        expect(_lit(tester, x), isTrue);
        expect(find.text(hint), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(hint), findsNothing);
        expect(_lit(tester, x), isFalse);
      });

      testWidgets('Reduce Motion drops the choose hint at once', (
        tester,
      ) async {
        const x = SettingsSearchItem.replayGain;
        await tester.pumpWidget(
          _page(
            focus: x,
            opt: 'Album',
            mounted: [(x, null)],
            choosing: {x},
            reduceMotion: true,
          ),
        );
        await settle(tester);
        expect(find.text(hint), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 2500));
        await tester.pump();
        expect(find.text(hint), findsNothing);
      });

      testWidgets('an option the row does not offer lands quietly', (
        tester,
      ) async {
        const x = SettingsSearchItem.replayGain;
        await tester.pumpWidget(
          _page(focus: x, opt: 'Nope', mounted: [(x, null)], choosing: {x}),
        );
        await settle(tester);
        expect(_lit(tester, x), isTrue);
        expect(find.textContaining('Tap to choose'), findsNothing);
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('a gated row with an option lands on the gate, gate hint '
          'wins', (tester) async {
        await tester.pumpWidget(
          _page(
            focus: SettingsSearchItem.crossfadeMode,
            opt: 'Album',
            mounted: [
              (SettingsSearchItem.transitions, null),
              (SettingsSearchItem.crossfadeEnable, null),
            ],
          ),
        );
        await settle(tester);
        expect(_lit(tester, SettingsSearchItem.crossfadeEnable), isTrue);
        expect(find.textContaining('Turn on'), findsOneWidget);
        expect(find.textContaining('Tap to choose'), findsNothing);
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('a per-device option lands on Cast Devices with a device '
          'hint', (tester) async {
        await tester.pumpWidget(
          _page(
            focus: SettingsSearchItem.castGapless,
            mounted: [(SettingsSearchItem.castDevices, null)],
          ),
        );
        await settle(tester);
        expect(_lit(tester, SettingsSearchItem.castDevices), isTrue);
        expect(
          find.text(
            _l10n.settingsSearchChooseDeviceHint(_l10n.castGaplessTitle),
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 1));
        expect(find.textContaining('Choose a device'), findsNothing);
      });
    });

    testWidgets('a mounted row is lit directly, with no hint', (tester) async {
      await tester.pumpWidget(
        _page(
          focus: SettingsSearchItem.likedQueue,
          mounted: [
            (SettingsSearchItem.albumQueue, null),
            (SettingsSearchItem.likedQueue, null),
          ],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(_lit(tester, SettingsSearchItem.likedQueue), isTrue);
      expect(_lit(tester, SettingsSearchItem.albumQueue), isFalse);
      expect(find.textContaining('Turn on'), findsNothing);
    });

    testWidgets('an unknown row with no gate or parent opens quietly', (
      tester,
    ) async {
      await tester.pumpWidget(
        _page(
          focus: SettingsSearchItem.replayGain,
          mounted: [(SettingsSearchItem.speedPitch, null)],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(_lit(tester, SettingsSearchItem.speedPitch), isFalse);
    });

    testWidgets(
      'opt is exact: the opt-keyed sibling lights, not a host above',
      (tester) async {
        const x = SettingsSearchItem.keyboardShortcuts;
        final mounted = [(x, null), (x, 'a'), (x, 'k'), (x, 'c')];
        await tester.pumpWidget(_page(focus: x, opt: 'k', mounted: mounted));
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(_lit(tester, x, 'k'), isTrue);
        expect(_lit(tester, x), isFalse);
        expect(_lit(tester, x, 'a'), isFalse);
        expect(_lit(tester, x, 'c'), isFalse);
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets('an unknown opt falls back to the host row, with no hint', (
      tester,
    ) async {
      const x = SettingsSearchItem.keyboardShortcuts;
      await tester.pumpWidget(
        _page(focus: x, opt: 'nope', mounted: [(x, null), (x, 'k')]),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(_lit(tester, x), isTrue);
      expect(_lit(tester, x, 'k'), isFalse);
      expect(find.textContaining('Turn on'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a cleared focus does not light a row that mounts later', (
      tester,
    ) async {
      const row = SettingsSearchItem.speedPitch;
      await tester.pumpWidget(_page(focus: row, mounted: const []));
      await tester.pumpWidget(_page(focus: null, mounted: [(row, null)]));
      await tester.pump();
      expect(_lit(tester, row), isFalse);
    });

    testWidgets('a new focus on an open page moves the tint', (tester) async {
      const a = SettingsSearchItem.albumQueue;
      const b = SettingsSearchItem.transitions;
      await tester.pumpWidget(_page(focus: a, mounted: [(a, null), (b, null)]));
      await tester.pump();
      expect(_lit(tester, a), isTrue);
      await tester.pumpWidget(_page(focus: b, mounted: [(a, null), (b, null)]));
      await tester.pump();
      expect(_lit(tester, b), isTrue);
      expect(_lit(tester, a), isFalse);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
