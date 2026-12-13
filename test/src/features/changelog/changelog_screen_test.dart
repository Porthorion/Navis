import '../../../helpers/dock_inset_probe.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/changelog/changelog_data.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/changelog/presentation/changelog_discovery_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/changelog/presentation/changelog_release_cover.dart';
import 'package:navis/src/features/changelog/presentation/changelog_release_details.dart';
import 'package:navis/src/features/changelog/presentation/changelog_screen.dart';
import 'package:navis/src/features/changelog/presentation/changelog_style.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';

const _seed = Color(0xFF6750A4);

final _overrides = [coverArtShapeProvider.overrideWithValue('rounded')];

const _android = {ChangelogPlatform.android};
const _ios = {ChangelogPlatform.ios};
const _mac = {ChangelogPlatform.macos};

/// A release with nothing for anyone but macOS.
const _macOnlyVersion = ChangelogVersion(
  version: '9.6.0',
  released: '2026-06-01',
  entries: <ChangelogEntry>[
    ChangelogEntry(
      'Mac window fix',
      type: ChangelogEntryType.fix,
      platforms: _mac,
    ),
    ChangelogEntry('Mac menu tweak', platforms: _mac),
  ],
);

Future<void> _pumpCard(
  WidgetTester tester,
  ChangelogDiscovery discovery,
  ChangelogPlatform platform,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ..._overrides,
        changelogPlatformProvider.overrideWithValue(platform),
        changelogToShowProvider.overrideWith((ref) async => discovery),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: ChangelogDiscoveryCard()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// One release whose entries are tagged by platform.
const _platformVersion = ChangelogVersion(
  version: '9.7.0',
  released: '2026-07-01',
  entries: <ChangelogEntry>[
    ChangelogEntry('Everywhere fix', type: ChangelogEntryType.fix),
    ChangelogEntry(
      'Mac only fix',
      type: ChangelogEntryType.fix,
      platforms: _mac,
    ),
    ChangelogEntry(
      'iPhone only fix',
      type: ChangelogEntryType.fix,
      platforms: _ios,
    ),
    ChangelogEntry(
      'Pair feature',
      type: ChangelogEntryType.newFeature,
      platforms: {ChangelogPlatform.android, ChangelogPlatform.ios},
    ),
    ChangelogEntry('Android only tweak', platforms: _android),
  ],
);

List<ChangelogEntry> _entries(ChangelogEntryType type, int count, String p) =>
    <ChangelogEntry>[
      for (var i = 1; i <= count; i++) ChangelogEntry('$p $i', type: type),
    ];

final List<ChangelogVersion> _versions = <ChangelogVersion>[
  ChangelogVersion(
    version: '9.9.1',
    released: '2026-09-29',
    entries: <ChangelogEntry>[
      ..._entries(ChangelogEntryType.fix, 2, 'Patch fix'),
    ],
  ),
  ChangelogVersion(
    version: '9.9.0',
    released: '2026-09-20',
    codename: 'Aurora',
    summary: 'A release summary.',
    entries: <ChangelogEntry>[
      ..._entries(ChangelogEntryType.newFeature, 2, 'New thing'),
      ..._entries(ChangelogEntryType.improvement, 3, 'Better thing'),
      ..._entries(ChangelogEntryType.fix, 8, 'Fixed thing'),
    ],
    highlights: const <ChangelogHighlight>[
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.equalizer,
        title: 'Equalizer',
        body: 'Shape the sound',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.speed,
        title: 'Speed and pitch',
        body: 'Precise control',
      ),
      ChangelogHighlight(
        icon: ChangelogHighlightIcon.headphones,
        title: 'AutoEQ',
        body: 'Headphone Profiles',
      ),
    ],
    specialThanks: const <String>['To a tester.'],
  ),
  ChangelogVersion(
    version: '9.8.3',
    released: '2026-09-01',
    entries: <ChangelogEntry>[
      ..._entries(ChangelogEntryType.fix, 1, 'Older fix'),
    ],
  ),
  ChangelogVersion(
    version: '9.8.0',
    released: '2026-08-20',
    entries: <ChangelogEntry>[
      ..._entries(ChangelogEntryType.newFeature, 1, 'Older feature'),
    ],
  ),
];

Future<void> _pump(
  WidgetTester tester, {
  String? initialVersion,
  Size size = const Size(390, 844),
  bool desktop = false,
  bool inPane = false,
  Brightness brightness = Brightness.light,
  List<ChangelogVersion>? versions,
  ChangelogPlatform platform = ChangelogPlatform.android,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  Widget screen = ChangelogScreen(
    versions: versions ?? _versions,
    initialVersion: initialVersion,
  );
  if (desktop) {
    screen = AdaptiveContextScope(
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: size,
        safePadding: EdgeInsets.zero,
      ),
      child: screen,
    );
  }
  if (inPane) {
    screen = SettingsPaneScope(
      pageColumn: 720,
      previewColumn: null,
      child: screen,
    );
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ..._overrides,
        changelogPlatformProvider.overrideWithValue(platform),
      ],
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? buildLightTheme(_seed)
            : buildDarkTheme(_seed),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in dockProbeSizes)
    testWidgets(
      'phone list pads for the floating dock @${size.width.toInt()}',
      (tester) async {
        await expectPageScrollsUnderDock(
          tester,
          () => _pump(
            tester,
            versions: <ChangelogVersion>[
              ..._versions,
              for (var i = 1; i <= 15; i++)
                ChangelogVersion(
                  version: '9.8.$i',
                  released: '2026-08-01',
                  entries: _entries(ChangelogEntryType.fix, 2, 'Older fix'),
                ),
            ],
          ),
          size: size,
        );
      },
    );

  group('version tile and chips (OF2 CL2)', () {
    Finder tileOf(String version) => find.descendant(
      of: find.byKey(ValueKey<String>('changelogReleaseHeader-$version')),
      matching: find.byType(ChangelogReleaseCover),
    );

    for (final version in <String>['9.9.0', '9.9.1', '9.8.3']) {
      testWidgets('release $version has a big version tile', (tester) async {
        await _pump(
          tester,
          initialVersion: version,
          size: const Size(390, 3000),
        );
        expect(tileOf(version), findsOneWidget);
        expect(tester.getSize(tileOf(version)), const Size(112, 112));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('chips sit under the hero, above Highlights', (tester) async {
      await _pump(tester, initialVersion: '9.9.0', size: const Size(390, 3000));
      final header = tester.getRect(
        find.byKey(const ValueKey<String>('changelogReleaseHeader-9.9.0')),
      );
      final chips = tester.getRect(
        find.byKey(const ValueKey<String>('changelogTypeChips')),
      );
      final highlights = tester.getTopLeft(find.text('Equalizer'));
      expect(chips.top, greaterThanOrEqualTo(header.bottom));
      expect(chips.bottom, lessThan(highlights.dy));
      expect(
        tester.getTopLeft(find.text('All Changes')).dy,
        greaterThan(chips.bottom),
      );
    });

    for (final size in <Size>[const Size(390, 3000), const Size(1280, 3000)])
      testWidgets(
        'a chip filters Highlights and All Changes at ${size.width.toInt()} wide, text 2.0x',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _pump(tester, initialVersion: '9.9.0', size: size);
          expect(find.text('Equalizer'), findsOneWidget);
          await tester.tap(find.widgetWithText(FilterChip, 'Improved'));
          await tester.pumpAndSettle();
          expect(find.text('Better thing 1'), findsOneWidget);
          expect(find.text('New thing 1'), findsNothing);
          // Highlights carry no type: they leave while a chip is active.
          expect(find.text('Equalizer'), findsNothing);
          expect(find.text('Highlights'), findsNothing);
          // Back to All: they return.
          await tester.tap(find.widgetWithText(FilterChip, 'All'));
          await tester.pumpAndSettle();
          expect(find.text('Equalizer'), findsOneWidget);
          expect(find.text('New thing 1'), findsOneWidget);
        },
      );

    for (final (width, scale) in <(double, double)>[
      (320, 1),
      (412, 2),
      (320, 2),
    ])
      testWidgets('the hero fits at ${width.toInt()} wide, text ${scale}x', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(tester, initialVersion: '9.9.0', size: Size(width, 3000));
        expect(tester.takeException(), isNull);
        final chips = tester.getRect(
          find.byKey(const ValueKey<String>('changelogTypeChips')),
        );
        expect(chips.right, lessThanOrEqualTo(width));
      });
  });

  testWidgets('a major release opens like an album', (tester) async {
    await _pump(tester, initialVersion: '9.9.0');

    expect(
      find.byKey(const ValueKey<String>('changelogReleaseHeader-9.9.0')),
      findsOneWidget,
    );
    expect(find.text('Aurora'), findsOneWidget);
    expect(find.text('Navis 9.9'), findsOneWidget);
    expect(find.text('Sep 20, 2026 • 13 changes'), findsOneWidget);
    expect(find.text('Equalizer'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('changelogTypographicCover')),
      findsWidgets,
    );
    await expectLater(
      find.byType(ChangelogScreen),
      matchesGoldenFile('goldens/changelog_major_phone_light.png'),
    );
  });

  testWidgets('the newest patch shows its header and its major', (
    tester,
  ) async {
    await _pump(tester, brightness: Brightness.dark);

    expect(find.text('Navis 9.9.1'), findsOneWidget);
    expect(find.text('Part of Navis 9.9 “Aurora”'), findsOneWidget);
    expect(find.text('Earlier Releases'), findsOneWidget);
    await expectLater(
      find.byType(ChangelogScreen),
      matchesGoldenFile('goldens/changelog_patch_phone_dark.png'),
    );
  });

  testWidgets('a patch links to its major release', (tester) async {
    await _pump(tester, size: const Size(390, 3000));

    await tester.tap(
      find.byKey(const ValueKey<String>('changelogParentMajor')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('changelogReleaseHeader-9.9.0')),
      findsOneWidget,
    );
    expect(find.text('Releases'), findsOneWidget);
  });

  testWidgets('fixes collapse past five and expand on request', (tester) async {
    await _pump(tester, initialVersion: '9.9.0', size: const Size(390, 3000));

    expect(find.text('Fixed thing 5'), findsOneWidget);
    expect(find.text('Fixed thing 6'), findsNothing);
    expect(find.text('Show 3 more fixes'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('changelogToggleFixes')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fixed thing 8'), findsOneWidget);
    expect(find.text('Show Fewer Fixes'), findsOneWidget);
  });

  testWidgets('type chips show one kind of change at a time', (tester) async {
    await _pump(tester, initialVersion: '9.9.0', size: const Size(390, 3000));

    // Counts ride on the chips; All leads and starts selected.
    expect(find.widgetWithText(FilterChip, 'All'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'New'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Improved'), findsOneWidget);
    expect(
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, 'All'))
          .selected,
      isTrue,
    );

    await tester.tap(find.widgetWithText(FilterChip, 'New'));
    await tester.pumpAndSettle();
    expect(find.text('New thing 1'), findsOneWidget);
    expect(find.text('Better thing 1'), findsNothing);
    expect(find.text('Fixed thing 1'), findsNothing);
    expect(
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, 'New'))
          .selected,
      isTrue,
    );

    // The chip row scrolls; bring the last chip into view first.
    final fixedChip = find.widgetWithText(FilterChip, 'Fixed');
    await tester.ensureVisible(fixedChip);
    await tester.pumpAndSettle();
    await tester.tap(fixedChip);
    await tester.pumpAndSettle();
    // A filtered view is never collapsed.
    expect(find.text('Fixed thing 8'), findsOneWidget);
    expect(find.text('New thing 1'), findsNothing);
  });

  testWidgets('a filtered view has no fold toggle and chips are 48dp tall', (
    tester,
  ) async {
    await _pump(tester, initialVersion: '9.9.0', size: const Size(390, 3000));

    await tester.tap(
      find.byKey(const ValueKey<String>('changelogToggleFixes')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Fixed'));
    await tester.pumpAndSettle();

    expect(find.text('Fixed thing 8'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('changelogToggleFixes')),
      findsNothing,
    );
    expect(
      tester.getSize(find.widgetWithText(FilterChip, 'All')).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('All shows every change again after a filter', (tester) async {
    await _pump(tester, initialVersion: '9.9.0', size: const Size(390, 3000));

    await tester.tap(find.widgetWithText(FilterChip, 'New'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'All'));
    await tester.pumpAndSettle();

    for (final type in ['newFeature', 'improvement', 'fix']) {
      expect(
        find.byKey(ValueKey<String>('changelogSection-9.9.0-$type')),
        findsOneWidget,
      );
    }
    expect(find.text('New thing 2'), findsOneWidget);
    expect(find.text('Better thing 3'), findsOneWidget);
    // Fixes fold past five in the unfiltered view.
    expect(find.text('Fixed thing 5'), findsOneWidget);
    expect(find.text('Fixed thing 6'), findsNothing);
    // Every entry carries its type tag, not a subheading per type.
    expect(find.text('NEW'), findsNWidgets(2));
    expect(find.text('IMPROVED'), findsNWidgets(3));
    expect(find.text('FIXED'), findsNWidgets(5));
  });

  testWidgets('the version query opens that release', (tester) async {
    await _pump(tester, initialVersion: '9.8.0', size: const Size(390, 3000));

    expect(
      find.byKey(const ValueKey<String>('changelogReleaseHeader-9.8.0')),
      findsOneWidget,
    );
    expect(find.text('Older feature 1'), findsWidgets);
    expect(find.text('Patch fix 1'), findsNothing);
  });

  testWidgets('tapping an earlier release shows it', (tester) async {
    await _pump(tester, size: const Size(390, 3000));

    expect(find.text('Older fix 1'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey<String>('changelogReleaseRow-9.8.3')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('changelogReleaseHeader-9.8.3')),
      findsOneWidget,
    );
    expect(find.text('Older fix 1'), findsOneWidget);
  });

  testWidgets('desktop lists releases beside the selected one', (tester) async {
    await _pump(
      tester,
      size: const Size(1280, 800),
      desktop: true,
      brightness: Brightness.dark,
    );

    expect(
      find.byKey(const ValueKey<String>('changelogVersionRail')),
      findsOneWidget,
    );
    expect(find.text('Navis 9.9.1'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey<String>('changelogVersionRail')),
        matching: find.byKey(
          const ValueKey<String>('changelogReleaseRow-9.9.0'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('changelogReleaseHeader-9.9.0')),
      findsOneWidget,
    );
    await expectLater(
      find.byType(ChangelogScreen),
      matchesGoldenFile('goldens/changelog_major_desktop_dark.png'),
    );
  });

  testWidgets('in the Settings pane the release uses one column, no rail', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(1280, 800),
      desktop: true,
      inPane: true,
      initialVersion: '9.9.0',
    );

    expect(
      find.byKey(const ValueKey<String>('changelogVersionRail')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('changelogReleaseHeader-9.9.0')),
      findsOneWidget,
    );
    expect(find.byType(BackButton), findsNothing);
    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('a release icon is painted in the accent colours of the theme', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 520);
    addTearDown(tester.view.reset);

    final light = buildLightTheme(_seed);
    final dark = buildDarkTheme(_seed);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides,
        child: MaterialApp(
          home: Column(
            children: <Widget>[
              _IconCoverSample(theme: light),
              _IconCoverSample(theme: dark),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('changelogTypographicCover')),
      findsNothing,
    );
    final pictures = tester
        .widgetList<SvgPicture>(find.byType(SvgPicture))
        .toList();
    expect(pictures, hasLength(6));
    for (final (index, picture) in pictures.indexed) {
      final scheme = (index < 3 ? light : dark).colorScheme;
      expect(
        picture.colorFilter,
        ColorFilter.mode(scheme.onPrimary, BlendMode.srcIn),
      );
    }
    await expectLater(
      find.byType(Column).first,
      matchesGoldenFile('goldens/changelog_icon_cover_light_dark.png'),
    );
  });

  testWidgets('a missing release icon falls back to the typographic cover', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides,
        child: const MaterialApp(
          home: Scaffold(
            body: ChangelogReleaseCover(
              version: ChangelogVersion(
                version: '9.9.0',
                entries: <ChangelogEntry>[],
                iconAsset: 'assets/changelog/does-not-exist.png',
              ),
              size: 112,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('changelogTypographicCover')),
      findsOneWidget,
    );
    expect(find.text('9.9'), findsOneWidget);
  });

  group('platform entries', () {
    Future<void> pumpPlatform(
      WidgetTester tester,
      ChangelogPlatform platform,
    ) => _pump(
      tester,
      initialVersion: '9.7.0',
      size: const Size(390, 3000),
      versions: const [_platformVersion],
      platform: platform,
    );

    testWidgets('shows all-platform and current-platform entries only', (
      tester,
    ) async {
      await pumpPlatform(tester, ChangelogPlatform.android);

      expect(find.text('Everywhere fix'), findsOneWidget);
      // A release without highlights also lists its new features up top.
      expect(find.text('Pair feature'), findsNWidgets(2));
      expect(find.text('Android only tweak'), findsOneWidget);
      expect(find.text('Mac only fix'), findsNothing);
      expect(find.text('iPhone only fix'), findsNothing);
      expect(find.text('2 changes for other platforms'), findsOneWidget);
    });

    testWidgets('other platforms collapse behind one line and expand', (
      tester,
    ) async {
      await pumpPlatform(tester, ChangelogPlatform.macos);

      expect(find.text('Mac only fix'), findsOneWidget);
      expect(find.text('Android only tweak'), findsNothing);
      expect(find.text('3 changes for other platforms'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('changelogToggleOtherPlatforms')),
      );
      await tester.pumpAndSettle();
      expect(find.text('iPhone only fix'), findsOneWidget);
      expect(find.text('Android only tweak'), findsOneWidget);
      // Entries sit under one heading per platform set.
      expect(find.text('iOS'), findsOneWidget);
      expect(find.text('Android and iOS'), findsOneWidget);
      expect(find.text('Hide changes for other platforms'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('changelogToggleOtherPlatforms')),
      );
      await tester.pumpAndSettle();
      expect(find.text('iPhone only fix'), findsNothing);
    });

    testWidgets('other-platform entries are grouped under platform headings', (
      tester,
    ) async {
      const version = ChangelogVersion(
        version: '9.8.0',
        released: '2026-07-02',
        entries: <ChangelogEntry>[
          ChangelogEntry('Everywhere fix', type: ChangelogEntryType.fix),
          ChangelogEntry(
            'Desktop tweak',
            platforms: {
              ChangelogPlatform.macos,
              ChangelogPlatform.windows,
              ChangelogPlatform.linux,
            },
          ),
          ChangelogEntry('Mac one', platforms: _mac),
          ChangelogEntry('Android one', platforms: _android),
          ChangelogEntry('Mac two', platforms: _mac),
        ],
      );
      await _pump(
        tester,
        initialVersion: '9.8.0',
        size: const Size(390, 3000),
        versions: const [version],
        platform: ChangelogPlatform.ios,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('changelogToggleOtherPlatforms')),
      );
      await tester.pumpAndSettle();

      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      final order = ['Android', 'Android one', 'macOS', 'Mac one', 'Mac two']
        ..addAll(['Desktop', 'Desktop tweak']);
      for (final text in order) {
        expect(find.text(text), findsOneWidget);
      }
      for (var i = 1; i < order.length; i++) {
        expect(top(order[i]), greaterThan(top(order[i - 1])), reason: order[i]);
      }
    });

    testWidgets('a shared entry names its platforms, a solo one does not', (
      tester,
    ) async {
      await pumpPlatform(tester, ChangelogPlatform.android);

      // The platforms follow the type tag; "Android" alone never appears.
      expect(
        find.textContaining('· Android and iOS', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('· Android', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('no other-platform line when every entry applies', (
      tester,
    ) async {
      await _pump(tester, initialVersion: '9.9.0', size: const Size(390, 3000));

      expect(find.textContaining('for other platforms'), findsNothing);
    });

    testWidgets('the Home card counts only entries for this platform', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            changelogPlatformProvider.overrideWithValue(
              ChangelogPlatform.windows,
            ),
            changelogToShowProvider.overrideWith(
              (ref) async =>
                  const ChangelogDiscovery(current: _platformVersion),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: ChangelogDiscoveryCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Only "Everywhere fix" applies on Windows.
      expect(find.text('1 change'), findsOneWidget);
    });

    testWidgets('the release header and rows count only relevant entries', (
      tester,
    ) async {
      await pumpPlatform(tester, ChangelogPlatform.android);

      // Everywhere fix, Pair feature and Android only tweak of five.
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey<String>('changelogReleaseHeader-9.7.0'),
          ),
          matching: find.textContaining('• 3 changes'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('5 changes'), findsNothing);
    });

    testWidgets('the Home card is hidden when nothing is relevant', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        const ChangelogDiscovery(current: _macOnlyVersion),
        ChangelogPlatform.windows,
      );
      expect(find.byType(ChangelogDiscoveryCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
        findsNothing,
      );
      expect(find.textContaining('0 changes'), findsNothing);

      // Same for a featured major without highlights.
      await _pumpCard(
        tester,
        const ChangelogDiscovery(
          current: _macOnlyVersion,
          featured: _macOnlyVersion,
        ),
        ChangelogPlatform.windows,
      );
      expect(
        find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
        findsNothing,
      );

      // It still shows on the platform the changes are for.
      await _pumpCard(
        tester,
        const ChangelogDiscovery(current: _macOnlyVersion),
        ChangelogPlatform.macos,
      );
      expect(find.text('2 changes'), findsOneWidget);
    });

    testWidgets('a featured release with highlights still shows with none '
        'relevant', (tester) async {
      await _pumpCard(
        tester,
        ChangelogDiscovery(current: _versions[1], featured: _versions[1]),
        ChangelogPlatform.windows,
      );
      expect(find.text('Equalizer, Speed and pitch, AutoEQ'), findsOneWidget);
    });

    testWidgets('with nothing relevant the other platforms list is open, '
        'without a toggle', (tester) async {
      await _pump(
        tester,
        initialVersion: '9.6.0',
        size: const Size(390, 3000),
        versions: const [_macOnlyVersion],
        platform: ChangelogPlatform.windows,
      );

      expect(find.text('Mac window fix'), findsOneWidget);
      expect(find.text('Mac menu tweak'), findsOneWidget);
      // Both entries share one macOS heading.
      expect(find.text('macOS'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('changelogToggleOtherPlatforms')),
        findsNothing,
      );
    });

    testWidgets('the other platforms line announces its expanded state', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpPlatform(tester, ChangelogPlatform.macos);
      final toggle = find.byKey(
        const ValueKey<String>('changelogToggleOtherPlatforms'),
      );

      expect(
        tester.getSemantics(toggle),
        matchesSemantics(
          isButton: true,
          isEnabled: true,
          isFocusable: true,
          hasEnabledState: true,
          hasTapAction: true,
          hasFocusAction: true,
          hasExpandedState: true,
          isExpanded: false,
          label: '3 changes for other platforms',
        ),
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(toggle),
        matchesSemantics(
          isButton: true,
          isEnabled: true,
          isFocusable: true,
          hasEnabledState: true,
          hasTapAction: true,
          hasFocusAction: true,
          hasExpandedState: true,
          isExpanded: true,
          label: 'Hide changes for other platforms',
        ),
      );
      handle.dispose();
    });

    testWidgets('the other platforms list collapses again on another release', (
      tester,
    ) async {
      const other = ChangelogVersion(
        version: '9.7.1',
        entries: <ChangelogEntry>[
          ChangelogEntry('Everywhere patch', type: ChangelogEntryType.fix),
          ChangelogEntry(
            'iPhone patch',
            type: ChangelogEntryType.fix,
            platforms: _ios,
          ),
        ],
      );
      Future<void> pumpDetails(ChangelogVersion version) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              changelogPlatformProvider.overrideWithValue(
                ChangelogPlatform.android,
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: ChangelogReleaseDetails(version: version),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpDetails(_platformVersion);
      await tester.tap(
        find.byKey(const ValueKey<String>('changelogToggleOtherPlatforms')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mac only fix'), findsOneWidget);

      await pumpDetails(other);
      expect(find.text('iPhone patch'), findsNothing);
      expect(find.text('1 change for other platforms'), findsOneWidget);
    });
  });

  group('effectiveHighlights', () {
    test('curated highlights win and are not filtered', () {
      final highlights = effectiveHighlights(
        _versions[1],
        ChangelogPlatform.windows,
      );
      expect(highlights.map((h) => h.title), [
        'Equalizer',
        'Speed and pitch',
        'AutoEQ',
      ]);
    });

    test('the fallback keeps only new features relevant on the platform', () {
      List<String> titles(ChangelogPlatform p) =>
          effectiveHighlights(_platformVersion, p).map((h) => h.title).toList();

      expect(titles(ChangelogPlatform.android), ['Pair feature']);
      expect(titles(ChangelogPlatform.macos), isEmpty);
    });
  });
}

/// The bundled 1.4 icon at the header, list and Home card sizes.
class _IconCoverSample extends StatelessWidget {
  const new({required this.theme});

  final ThemeData theme;

  static const _version = ChangelogVersion(
    version: '9.9.0',
    entries: <ChangelogEntry>[],
    iconAsset: 'assets/changelog/navi.svg',
  );

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: theme,
      child: ColoredBox(
        color: theme.colorScheme.surface,
        child: const Padding(
          padding: EdgeInsets.all(24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 24,
            children: <Widget>[
              ChangelogReleaseCover(version: _version, size: 208),
              ChangelogReleaseCover(version: _version, size: 112),
              ChangelogReleaseCover(version: _version, size: 48),
            ],
          ),
        ),
      ),
    );
  }
}
