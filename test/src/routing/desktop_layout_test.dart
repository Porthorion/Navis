import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';

void main() {
  group('touchSidePanelFits', () {
    // (width, height, fits): large/xl and not portrait (H >= W * 0.95).
    const table = <(double, double, bool)>[
      (1280, 800, true),
      (1376, 1032, true),
      (1199, 800, false),
      (1194, 834, false),
      (1032, 1376, false),
      (1200, 1139, true),
      (1200, 1140, false),
    ];
    for (final (width, height, fits) in table) {
      test('${width}x$height ${fits ? 'fits' : 'does not fit'}', () {
        expect(touchSidePanelFits(Size(width, height)), fits);
      });
    }

    test('panel widths and dock threshold', () {
      expect(kSidePanelDockWidth, 1200);
      expect(kDesktopSidePanelWidth, 360);
      expect(kTouchSidePanelWidth, 400);
    });
  });

  group('touchLyricsModeDevice', () {
    // The window or its rotation: shortest side >= 600 and, landscape, the
    // touch side panel fits.
    const table = <(double, double, bool)>[
      (1280, 800, true),
      (800, 1280, true),
      (1376, 1032, true),
      (1032, 1376, true),
      (1194, 834, false),
      (834, 1194, false),
      (1200, 540, false),
      (951, 669, false),
    ];
    for (final (width, height, shows) in table) {
      test('${width}x$height -> $shows', () {
        expect(touchLyricsModeDevice(Size(width, height)), shows);
      });
    }
  });

  group('desktopSidePanelDocks', () {
    const table = <(double, String, bool)>[
      (1200, 'docked', true),
      (1199, 'docked', false),
      (1920, 'floating', false),
      (1200, 'floating', false),
    ];
    for (final (width, style, docks) in table) {
      test('$width $style -> $docks', () {
        expect(desktopSidePanelDocks(width: width, style: style), docks);
      });
    }
  });

  group('desktopPlayerBarClusters', () {
    // (width, actions, centre, side, slot, oneRow); right derives from oneRow.
    const table = <(double, int, double, double, double, bool)>[
      (700, 6, 284, 192, 40, false),
      (759, 6, 343, 192, 44, false),
      (800, 6, 384, 192, 44, false),
      (800, 5, 400, 184, 44, false),
      (960, 6, 400, 264, 44, false),
      (1024, 5, 400, 296, 44, false),
      (1100, 5, 400, 334, 44, false),
      (1280, 6, 448, 400, 44, true),
      (1440, 6, 608, 400, 44, true),
      (1920, 6, 640, 624, 44, true),
      (2560, 5, 640, 944, 44, true),
    ];
    for (final (width, actions, centre, side, slot, oneRow) in table) {
      test('$width px, $actions actions', () {
        final c = desktopPlayerBarClusters(width, actions: actions);
        expect(c.centre, centre);
        expect(c.side, side);
        expect(c.slot, slot);
        expect(c.oneRow, oneRow);
        expect(c.right, oneRow ? actions * 40 + 8 + 138 : actions * 32);
      });
    }

    test('group spans the window less a 16 px inset each side', () {
      expect(desktopPlayerBarClusters(3440, actions: 6).group, 3408);
      expect(desktopPlayerBarClusters(3440, actions: 6).centre, 640);
      expect(desktopPlayerBarClusters(3440, actions: 6).side, 1384);
      expect(desktopPlayerBarClusters(2560, actions: 6).group, 2528);
      expect(desktopPlayerBarClusters(1472, actions: 6).group, 1440);
      expect(desktopPlayerBarClusters(1440, actions: 6).group, 1408);
      expect(desktopPlayerBarClusters(1000, actions: 6).group, 968);
    });

    test('one row starts at 1204 with casting and 1124 without', () {
      expect(desktopPlayerBarClusters(1203, actions: 6).oneRow, isFalse);
      expect(desktopPlayerBarClusters(1204, actions: 6).oneRow, isTrue);
      expect(desktopPlayerBarClusters(1123, actions: 5).oneRow, isFalse);
      expect(desktopPlayerBarClusters(1124, actions: 5).oneRow, isTrue);
    });

    test('every width from 700 to 3440 fits its clusters', () {
      for (final actions in [5, 6]) {
        for (var width = 700.0; width <= 3440; width++) {
          final c = desktopPlayerBarClusters(width, actions: actions);
          final reason = 'W $width, $actions actions';
          expect(c.right <= c.side, isTrue, reason: reason);
          expect(7 * c.slot <= c.centre, isTrue, reason: reason);
          expect(2 * c.side + c.centre, c.group, reason: reason);
        }
      }
    });
  });

  test('desktop resolver matrix keeps height and width gates stable', () {
    const cases = <(Size, bool)>[
      (Size(480, 320), false),
      (Size(720, 405), false),
      (Size(799, 599), false),
      (Size(800, 600), true),
      (Size(1008, 640), true),
      (Size(1366, 768), true),
      (Size(1600, 900), true),
      (Size(3440, 600), true),
      (Size(799, 1200), false),
      (Size(3440, 599), false),
    ];
    for (final entry in cases) {
      expect(
        supportsDesktopView(entry.$1),
        entry.$2,
        reason: 'viewport ${entry.$1}',
      );
    }
  });

  test('Mini Player resolver enforces its complete minimum viewport', () {
    expect(supportsMiniPlayer(const Size(559, 360)), isFalse);
    expect(supportsMiniPlayer(const Size(560, 359)), isFalse);
    expect(supportsMiniPlayer(const Size(560, 360)), isTrue);
    expect(supportsMiniPlayer(const Size(720, 405)), isTrue);
  });

  test('resolveDesktopLayoutClass uses expected breakpoints', () {
    expect(resolveDesktopLayoutClass(1007), DesktopLayoutClass.compactDesktop);
    expect(resolveDesktopLayoutClass(1008), DesktopLayoutClass.standardDesktop);
    expect(resolveDesktopLayoutClass(1599), DesktopLayoutClass.standardDesktop);
    expect(
      resolveDesktopLayoutClass(1600),
      DesktopLayoutClass.ultraWideDesktop,
    );
  });

  test('resolveDesktopHeightClass bands the window height', () {
    expect(resolveDesktopHeightClass(600), DesktopHeightClass.short);
    expect(resolveDesktopHeightClass(759), DesktopHeightClass.short);
    expect(resolveDesktopHeightClass(760), DesktopHeightClass.regular);
    expect(resolveDesktopHeightClass(959), DesktopHeightClass.regular);
    expect(resolveDesktopHeightClass(960), DesktopHeightClass.tall);
    expect(resolveDesktopHeightClass(2160), DesktopHeightClass.tall);
    expect(DesktopHeightClass.regular.pick(short: 1, regular: 2, tall: 3), 2);
  });

  test('resolveAdaptiveLayoutClass uses expected breakpoints', () {
    expect(resolveAdaptiveLayoutClass(599), AdaptiveLayoutClass.phoneCompact);
    expect(resolveAdaptiveLayoutClass(600), AdaptiveLayoutClass.tabletMedium);
    expect(resolveAdaptiveLayoutClass(839), AdaptiveLayoutClass.tabletMedium);
    expect(resolveAdaptiveLayoutClass(840), AdaptiveLayoutClass.tabletExpanded);
  });

  test(
    'resolveAdaptiveShellMode returns compact mode for tight phone landscape',
    () {
      expect(
        resolveAdaptiveShellMode(
          desktopRuntime: false,
          viewportSize: const Size(900, 420),
          safePadding: EdgeInsets.zero,
        ),
        AdaptiveShellMode.compactWideLandscape,
      );
    },
  );

  test('resolveAdaptiveShellMode returns rail for taller phone landscape', () {
    expect(
      resolveAdaptiveShellMode(
        desktopRuntime: false,
        viewportSize: const Size(900, 620),
        safePadding: EdgeInsets.zero,
      ),
      AdaptiveShellMode.standardRail,
    );
  });

  test(
    'resolveAdaptiveShellMode keeps the standard rail for 16:9 tablet sizes',
    () {
      // Height, not aspect ratio, decides the compact rail: a 16:9 tablet
      // (or a same-sized car display) is tall enough for the standard rail.
      for (final size in const <Size>[Size(1280, 720), Size(1408, 792)]) {
        expect(
          resolveAdaptiveShellMode(
            desktopRuntime: false,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
          AdaptiveShellMode.standardRail,
          reason: '$size',
        );
      }
    },
  );

  test('resolveAdaptiveShellMode keeps standardRail for tablet-like aspect ratios (≤1.65)', () {
    // 4:3-ish tablet landscape: aspect ratio ≈ 1.43, should stay on rail.
    expect(
      resolveAdaptiveShellMode(
        desktopRuntime: false,
        viewportSize: const Size(1366, 955),
        safePadding: EdgeInsets.zero,
      ),
      AdaptiveShellMode.standardRail,
    );
  });

  group('I28 short landscape phones use the compact wide shell', () {
    const compact = AdaptiveShellMode.compactWideLandscape;
    const bottomNav = AdaptiveShellMode.phoneBottomNav;
    const rail = AdaptiveShellMode.standardRail;
    const sideStrip = AdaptiveShellMode.sideStripNav;

    // (size, padding as the device reports it, expected mode)
    const cases = <(Size, EdgeInsets, AdaptiveShellMode)>[
      // Short and at least 600 wide: compact wide, whatever the width.
      (Size(667, 375), EdgeInsets.zero, compact), // iPhone SE
      (Size(812, 375), EdgeInsets.fromLTRB(44, 0, 44, 21), compact),
      (Size(780, 360), EdgeInsets.only(left: 48), compact), // 3-button nav
      (Size(678, 466), EdgeInsets.only(bottom: 118), compact), // strip bottom
      (Size(678, 466), EdgeInsets.only(top: 84, bottom: 34), compact),
      (Size(797, 411), EdgeInsets.zero, compact), // Pixel Fold folded
      (Size(844, 390), EdgeInsets.fromLTRB(47, 0, 47, 21), compact),
      (Size(932, 430), EdgeInsets.fromLTRB(59, 0, 59, 21), compact),
      (Size(900, 420), EdgeInsets.zero, compact),
      // Boundaries: the rail fits at 480 high, not at 479; 600 wide is the
      // smallest compact wide window.
      (Size(700, 479), EdgeInsets.zero, compact),
      (Size(700, 480), EdgeInsets.zero, bottomNav),
      (Size(600, 400), EdgeInsets.zero, compact),
      (Size(599, 400), EdgeInsets.zero, bottomNav),
      // An 800x480 car head unit with no insets: the rail fits.
      (Size(800, 480), EdgeInsets.zero, bottomNav),
      // Too narrow for the rail, or the rail fits: bottom navigation.
      (Size(560, 400), EdgeInsets.zero, bottomNav),
      (Size(700, 520), EdgeInsets.zero, bottomNav),
      (Size(375, 667), EdgeInsets.zero, bottomNav),
      // The folded Duo cover: the side strip now hosts the navigation (I29).
      (Size(466, 678), EdgeInsets.fromLTRB(0, 0, 84, 34), sideStrip),
      // Tall enough for the standard rail.
      (Size(900, 620), EdgeInsets.zero, rail),
      (Size(1280, 720), EdgeInsets.zero, rail),
      (Size(1366, 955), EdgeInsets.zero, rail),
      // I46 iPads (no side insets). 11 and 10th-gen portrait stay under the
      // 840 rail breakpoint on purpose: they keep the bottom bar.
      (Size(1032, 1376), EdgeInsets.zero, rail), // 13" portrait
      (Size(1376, 1032), EdgeInsets.zero, rail), // 13" landscape
      (Size(1024, 1366), EdgeInsets.zero, rail), // 12.9" portrait
      (Size(834, 1194), EdgeInsets.zero, bottomNav), // 11" portrait
      (Size(1194, 834), EdgeInsets.zero, rail), // 11" landscape
      (Size(820, 1180), EdgeInsets.zero, bottomNav), // 10th gen portrait
      (Size(756, 1158), EdgeInsets.zero, bottomNav), // mini portrait
      (Size(1158, 756), EdgeInsets.zero, rail), // mini landscape
      (Size(744, 1133), EdgeInsets.zero, bottomNav), // mini (older) portrait
      (Size(1133, 744), EdgeInsets.zero, rail), // mini (older) landscape
      (Size(981, 1032), EdgeInsets.zero, rail), // Split View 2/3 of 13"
      (Size(678, 1024), EdgeInsets.zero, bottomNav), // Split View 1/2
      (Size(507, 1032), EdgeInsets.zero, bottomNav), // Split View 1/3
      (Size(320, 1376), EdgeInsets.zero, bottomNav), // Slide Over
    ];

    test('resolves the mode matrix by size and insets', () {
      for (final (size, padding, expected) in cases) {
        expect(
          resolveAdaptiveShellMode(
            desktopRuntime: false,
            viewportSize: size,
            safePadding: padding,
          ),
          expected,
          reason: '$size $padding',
        );
      }
    });

    test('a desktop runtime always keeps the standard rail', () {
      expect(
        resolveAdaptiveShellMode(
          desktopRuntime: true,
          viewportSize: const Size(667, 375),
          safePadding: EdgeInsets.zero,
        ),
        rail,
      );
    });

    testWidgets('the keyboard does not flip the mode (viewPadding decides)', (
      tester,
    ) async {
      // 700x500 sits on the rail-fit boundary: 500 - 34 - 44 = 422 < 436, but
      // with the home indicator dropped by the keyboard it would be 456.
      for (final size in const <Size>[Size(678, 466), Size(700, 500)]) {
        AdaptiveContext? resolved;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: EdgeInsets.zero,
              viewPadding: const EdgeInsets.only(bottom: 34),
              viewInsets: const EdgeInsets.only(bottom: 200),
            ),
            child: Builder(
              builder: (context) {
                resolved = resolveAdaptiveContextFor(
                  context,
                  desktopRuntimeOverride: false,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(resolved!.useCompactWideLandscape, isTrue, reason: '$size');
      }
    });
  });

  group('I29 a wide side strip hosts the navigation pill', () {
    const sideStrip = AdaptiveShellMode.sideStripNav;
    const bottomNav = AdaptiveShellMode.phoneBottomNav;

    AdaptiveShellMode resolve(
      Size size,
      EdgeInsets padding, {
      bool desktop = false,
    }) => resolveAdaptiveShellMode(
      desktopRuntime: desktop,
      viewportSize: size,
      safePadding: padding,
    );

    test('resolves the strip matrix by size and insets', () {
      const cases = <(String, Size, EdgeInsets, AdaptiveShellMode)>[
        (
          'Duo cover, strip right',
          Size(466, 678),
          EdgeInsets.fromLTRB(0, 0, 84, 34),
          sideStrip,
        ),
        (
          'Duo cover, strip left',
          Size(466, 678),
          EdgeInsets.fromLTRB(84, 0, 0, 34),
          sideStrip,
        ),
        (
          'inset exactly 48',
          Size(466, 678),
          EdgeInsets.fromLTRB(0, 0, 48, 34),
          sideStrip,
        ),
        (
          'inset 47 is too narrow',
          Size(466, 678),
          EdgeInsets.fromLTRB(0, 0, 47, 34),
          bottomNav,
        ),
        (
          'iPhone 16',
          Size(393, 852),
          EdgeInsets.only(top: 59, bottom: 34),
          bottomNav,
        ),
        ('iPhone SE', Size(375, 667), EdgeInsets.zero, bottomNav),
        (
          'too short landscape',
          Size(466, 440),
          EdgeInsets.fromLTRB(0, 0, 84, 0),
          bottomNav,
        ),
        (
          'too short portrait',
          Size(400, 450),
          EdgeInsets.fromLTRB(0, 0, 84, 34),
          bottomNav,
        ),
        (
          'Duo unfolded portrait',
          Size(669, 951),
          EdgeInsets.only(bottom: 34),
          bottomNav,
        ),
        (
          'Duo unfolded landscape strip',
          Size(951, 669),
          EdgeInsets.fromLTRB(0, 0, 84, 34),
          AdaptiveShellMode.standardRail,
        ),
        (
          'Duo cover rotated (I28)',
          Size(678, 466),
          EdgeInsets.fromLTRB(0, 0, 84, 34),
          AdaptiveShellMode.compactWideLandscape,
        ),
      ];
      for (final (name, size, padding, expected) in cases) {
        expect(
          resolve(size, padding),
          expected,
          reason: '$name $size $padding',
        );
      }
    });

    test('the height gate is reserve + pill + mini player + 16', () {
      // 168 + 216 + 64 + 16 = 464 above the bottom inset.
      const strip = EdgeInsets.fromLTRB(0, 0, 84, 34);
      expect(resolve(const Size(466, 498), strip), sideStrip);
      expect(resolve(const Size(466, 497), strip), bottomNav);
    });

    test('sideStripOf picks the physical side with the larger inset', () {
      expect(sideStripOf(const EdgeInsets.only(right: 84)), (
        onRight: true,
        inset: 84.0,
      ));
      expect(sideStripOf(const EdgeInsets.only(left: 84)), (
        onRight: false,
        inset: 84.0,
      ));
      expect(sideStripOf(const EdgeInsets.fromLTRB(60, 0, 48, 0)), (
        onRight: false,
        inset: 60.0,
      ));
      expect(sideStripOf(EdgeInsets.zero), (onRight: true, inset: 0.0));
    });

    test('a desktop runtime keeps the standard rail', () {
      expect(
        resolve(
          const Size(466, 678),
          const EdgeInsets.fromLTRB(0, 0, 84, 34),
          desktop: true,
        ),
        AdaptiveShellMode.standardRail,
      );
    });

    testWidgets('the keyboard does not flip the mode (viewPadding decides)', (
      tester,
    ) async {
      AdaptiveContext? resolved;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(466, 678),
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.fromLTRB(0, 0, 84, 34),
            viewInsets: EdgeInsets.only(bottom: 250),
          ),
          child: Builder(
            builder: (context) {
              resolved = resolveAdaptiveContextFor(
                context,
                desktopRuntimeOverride: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(resolved!.adaptiveShellMode, sideStrip);
      expect(resolved!.useRailNavigation, isFalse);
    });
  });

  group('S1a touch navigation matrix', () {
    const rail = AdaptiveShellMode.standardRail;
    const bottomNav = AdaptiveShellMode.phoneBottomNav;
    const strip = EdgeInsets.fromLTRB(0, 0, 84, 34);

    // size, padding, desktop, mode, isPhoneFormFactor
    final rows = <(String, Size, EdgeInsets, bool, AdaptiveShellMode, bool)>[
      ('ipadL', const Size(1376, 1032), EdgeInsets.zero, false, rail, false),
      ('ipadP', const Size(1032, 1376), EdgeInsets.zero, false, rail, false),
      (
        'ipad11P',
        const Size(834, 1194),
        EdgeInsets.zero,
        false,
        bottomNav,
        false,
      ),
      ('ipad11L', const Size(1194, 834), EdgeInsets.zero, false, rail, false),
      ('tabL', const Size(1280, 800), EdgeInsets.zero, false, rail, false),
      ('fold', const Size(852, 883), EdgeInsets.zero, false, rail, false),
      ('tablet841', const Size(841, 701), EdgeInsets.zero, false, rail, false),
      (
        'split678',
        const Size(678, 1032),
        EdgeInsets.zero,
        false,
        bottomNav,
        false,
      ),
      (
        'split507',
        const Size(507, 1032),
        EdgeInsets.zero,
        false,
        bottomNav,
        true,
      ),
      ('phone', const Size(390, 844), EdgeInsets.zero, false, bottomNav, true),
      (
        'phoneL short',
        const Size(844, 390),
        EdgeInsets.zero,
        false,
        AdaptiveShellMode.compactWideLandscape,
        true,
      ),
      (
        'phoneL tall',
        const Size(1000, 560),
        EdgeInsets.zero,
        false,
        rail,
        true,
      ),
      (
        'Duo strip',
        const Size(466, 678),
        strip,
        false,
        AdaptiveShellMode.sideStripNav,
        true,
      ),
      ('desktop 960', const Size(960, 720), EdgeInsets.zero, true, rail, false),
      (
        'desktop 1920',
        const Size(1920, 1080),
        EdgeInsets.zero,
        true,
        rail,
        false,
      ),
    ];

    test('mode and context flags per size', () {
      for (final (name, size, padding, desktop, mode, phone) in rows) {
        final context = resolveAdaptiveContext(
          desktopRuntime: desktop,
          viewportSize: size,
          safePadding: padding,
        );
        expect(context.adaptiveShellMode, mode, reason: name);
        expect(context.isPhoneFormFactor, phone, reason: name);
        // The desktop shell has its own flags; touch rail flags follow mode.
        expect(
          context.useStandardRailNavigation,
          !desktop && mode == rail,
          reason: name,
        );
        expect(
          context.useRailNavigation,
          !desktop &&
              (mode == rail || mode == AdaptiveShellMode.compactWideLandscape),
          reason: name,
        );
      }
    });

    testWidgets('unscoped 834x1194 resolves to the bottom nav', (tester) async {
      AdaptiveContext? resolved;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(834, 1194)),
          child: Builder(
            builder: (context) {
              resolved = resolveAdaptiveContextFor(
                context,
                desktopRuntimeOverride: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(resolved!.adaptiveShellMode, bottomNav);
      expect(resolved!.useRailNavigation, isFalse);
    });
  });

  test('desktop runtime always resolves to the desktop workspace', () {
    final context = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: const Size(700, 1000),
      safePadding: EdgeInsets.zero,
    );

    expect(context.desktopRuntime, isTrue);
    expect(context.useDesktopShell, isTrue);
    expect(context.useRailNavigation, isFalse);
    expect(context.isPhoneFormFactor, isFalse);
  });

  test('compact desktop does not fall back to the tablet rail shell', () {
    final context = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: const Size(840, 1000),
      safePadding: EdgeInsets.zero,
    );

    expect(context.useDesktopShell, isTrue);
    expect(context.useStandardRailNavigation, isFalse);
    expect(context.useRailNavigation, isFalse);
    expect(context.desktopLayoutClass, DesktopLayoutClass.compactDesktop);
  });

  test('resolveAdaptiveContext enables desktop shell only at wide widths', () {
    final context = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: const Size(1200, 1000),
      safePadding: EdgeInsets.zero,
    );

    expect(context.desktopWide, isTrue);
    expect(context.useDesktopShell, isTrue);
    expect(context.useRailNavigation, isFalse);
  });

  test('resolveAdaptiveInputPolicy enables traversal and escape parity for tablet/desktop', () {
    final tabletContext = resolveAdaptiveContext(
      desktopRuntime: false,
      viewportSize: const Size(840, 1000),
      safePadding: EdgeInsets.zero,
    );
    final tabletPolicy = resolveAdaptiveInputPolicy(
      adaptiveContext: tabletContext,
    );
    expect(tabletPolicy.enableDeterministicTraversal, isTrue);
    expect(tabletPolicy.enableEscapeOverlayPriority, isTrue);
    expect(tabletPolicy.enableDesktopCommandShortcuts, isTrue);
    expect(tabletPolicy.enableDesktopPointerAffordances, isTrue);
    expect(tabletPolicy.enableSecondaryClickMenus, isTrue);

    final desktopContext = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: const Size(1366, 900),
      safePadding: EdgeInsets.zero,
    );
    final desktopPolicy = resolveAdaptiveInputPolicy(
      adaptiveContext: desktopContext,
    );
    expect(desktopPolicy.enableDeterministicTraversal, isTrue);
    expect(desktopPolicy.enableEscapeOverlayPriority, isTrue);
    expect(desktopPolicy.enableDesktopCommandShortcuts, isTrue);
    expect(desktopPolicy.enableDesktopPointerAffordances, isTrue);
    expect(desktopPolicy.enableSecondaryClickMenus, isTrue);
  });

  test('command shortcuts follow form factor: tablets on, phones off', () {
    bool shortcutsAt(Size size, {bool desktop = false}) =>
        resolveAdaptiveInputPolicy(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
        ).enableDesktopCommandShortcuts;

    expect(shortcutsAt(const Size(1032, 1376)), isTrue);
    expect(shortcutsAt(const Size(834, 1194)), isTrue);
    expect(shortcutsAt(const Size(1376, 1032)), isTrue);
    expect(shortcutsAt(const Size(390, 844)), isFalse);
    expect(shortcutsAt(const Size(844, 390)), isFalse);
    expect(shortcutsAt(const Size(1366, 900), desktop: true), isTrue);
    expect(shortcutsAt(const Size(500, 400), desktop: true), isTrue);
  });

  test('pointer affordances follow size: tablets on, phones off', () {
    AdaptiveInputPolicy policyFor(Size size, {bool desktop = false}) =>
        resolveAdaptiveInputPolicy(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
        );

    for (final size in const <Size>[
      Size(1032, 1376),
      Size(834, 1194),
      Size(1376, 1032),
    ]) {
      final policy = policyFor(size);
      expect(policy.enableSecondaryClickMenus, isTrue, reason: '$size');
      expect(policy.enableDesktopPointerAffordances, isTrue, reason: '$size');
    }
    // Phones, including wide phone landscape, stay touch-only.
    for (final size in const <Size>[Size(390, 844), Size(844, 390)]) {
      final policy = policyFor(size);
      expect(policy.enableSecondaryClickMenus, isFalse, reason: '$size');
      expect(policy.enableDesktopPointerAffordances, isFalse, reason: '$size');
    }
    // Desktop is unchanged at any window size.
    for (final size in const <Size>[Size(1366, 900), Size(500, 400)]) {
      final policy = policyFor(size, desktop: true);
      expect(policy.enableSecondaryClickMenus, isTrue, reason: '$size');
      expect(policy.enableDesktopPointerAffordances, isTrue, reason: '$size');
    }
  });

  test('desktop runtime never uses compact-wide phone fallback behavior', () {
    final context = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: const Size(900, 420),
      safePadding: EdgeInsets.zero,
    );

    expect(context.useDesktopShell, isTrue);
    expect(context.useCompactWideLandscape, isFalse);
  });

  test('mini player preset remains classified as a desktop workspace', () {
    final context = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: DesktopWindowController.miniDefaultSize,
      safePadding: EdgeInsets.zero,
    );

    expect(context.useDesktopShell, isTrue);
    expect(context.useCompactWideLandscape, isFalse);
  });

  test('desktop OS minimum remains desktop-only at narrow width', () {
    final context = resolveAdaptiveContext(
      desktopRuntime: true,
      viewportSize: DesktopWindowController.normalMinSize,
      safePadding: EdgeInsets.zero,
    );

    expect(context.useDesktopShell, isTrue);
    expect(context.useRailNavigation, isFalse);
  });

  testWidgets('resolveAdaptiveContextFor prefers scoped context', (
    tester,
  ) async {
    const scoped = AdaptiveContext(
      desktopRuntime: true,
      desktopWide: true,
      desktopLayoutClass: DesktopLayoutClass.standardDesktop,
      adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
      adaptiveShellMode: AdaptiveShellMode.standardRail,
      isPhoneFormFactor: false,
      useDesktopShell: true,
      useStandardRailNavigation: false,
      useCompactWideLandscape: false,
      useRailNavigation: false,
    );

    late AdaptiveContext resolved;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(599, 1000)),
        child: AdaptiveContextScope(
          adaptiveContext: scoped,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) {
                resolved = resolveAdaptiveContextFor(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    expect(resolved.useDesktopShell, isTrue);
    expect(resolved.desktopWide, isTrue);
  });

  testWidgets('resolveAdaptiveContextFor falls back when scope is absent', (
    tester,
  ) async {
    late AdaptiveContext resolved;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(1200, 1000)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              resolved = resolveAdaptiveContextFor(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(resolved.desktopRuntime, isDesktopRuntime);
    expect(resolved.useDesktopShell, isTrue);
  });
}
