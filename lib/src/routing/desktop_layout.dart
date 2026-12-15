/// @docImport 'package:navis/src/routing/app_shell.dart';
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Desktop width buckets used by desktop adaptive UI composition.
enum DesktopLayoutClass { compactDesktop, standardDesktop, ultraWideDesktop }

/// Desktop height bands: the desktop workspace sizes its player bar and detail
/// headers by window height so a short window keeps room for the content.
/// [tall] is the original sizing.
enum DesktopHeightClass {
  short,
  regular,
  tall;

  /// The value of the current band.
  T pick<T>({required T short, required T regular, required T tall}) =>
      switch (this) {
        DesktopHeightClass.short => short,
        DesktopHeightClass.regular => regular,
        DesktopHeightClass.tall => tall,
      };
}

/// Below this logical window height the desktop workspace is [DesktopHeightClass.short].
const double kDesktopShortHeightBelow = 760;

/// From this logical window height the desktop workspace is [DesktopHeightClass.tall].
const double kDesktopTallHeightFrom = 960;

/// Smallest logical viewport that can present the full desktop workspace.
const Size kDesktopViewMinimumSize = Size(800, 600);

/// Smallest supported logical viewport for the desktop Mini Player.
const Size kDesktopMiniPlayerMinimumSize = Size(560, 360);

/// Initial logical size used when the user enters the desktop Mini Player.
const Size kDesktopMiniPlayerDefaultSize = Size(720, 405);

/// From this window width the desktop Queue/Info side panel docks beside the
/// page (style Docked); below it, or when Floating, the panel overlays the
/// page area.
const double kSidePanelDockWidth = 1200;

/// Whether the desktop Queue/Info panel docks for a window [width] and the
/// persisted side panel [style] ('docked' or 'floating'). Floating is the
/// overlay at every width.
bool desktopSidePanelDocks({required double width, required String style}) =>
    style == 'docked' && width >= kSidePanelDockWidth;

/// Width of the desktop side panel, docked or overlaid.
const double kDesktopSidePanelWidth = 360;

/// Width of the side panel beside the full-window Now Playing on large/xl
/// touch layouts.
const double kTouchSidePanelWidth = 400;

/// Whether a touch window has room for the Now Playing side panel: wide
/// enough to dock and not portrait (height below 95 percent of the width).
bool touchSidePanelFits(Size window) =>
    window.width >= kSidePanelDockWidth && window.height < window.width * 0.95;

/// Whether a touch device can show Now Playing's lyrics mode in some
/// orientation (N4): at least 600 on its short side and, turned landscape, room
/// for the side panel. The mode itself follows the window ([touchSidePanelFits]).
bool touchLyricsModeDevice(Size window) =>
    window.shortestSide >= 600 &&
    touchSidePanelFits(Size(window.longestSide, window.shortestSide));

/// Widths of the desktop player bar's three clusters (left metadata, centre
/// transport and seek, right actions and volume) for a window [width], with
/// [actions] buttons in the right cluster. The group spans the window less a
/// 16 px inset each side (no centred island): the left cluster starts at the
/// left inset, the right one ends at the right inset and the transport stays
/// centred, so wide windows grow the side columns only. [slot] is one
/// transport slot (the transport row is `7 * slot` wide); [oneRow] puts the
/// volume slider beside the actions, otherwise it sits on a second row under
/// them.
({
  double group,
  double centre,
  double side,
  double right,
  double slot,
  bool oneRow,
})
desktopPlayerBarClusters(double width, {required int actions}) {
  final group = width - 32;
  final twoRowNeed = actions * 32.0;
  // Actions at 40, an 8 px gap, mute 40, the slider's 2 px gap and 96 of slider.
  final oneRowNeed = actions * 40.0 + 8 + 138;
  final minCentre = (group - 2 * twoRowNeed).clamp(280.0, 400.0);
  final centre = (group - 800).clamp(minCentre, 640.0);
  final side = (group - centre) / 2;
  final oneRow = side >= oneRowNeed;
  return (
    group: group,
    centre: centre,
    side: side,
    right: oneRow ? oneRowNeed : twoRowNeed,
    slot: (centre / 7).floorToDouble().clamp(40.0, 44.0),
    oneRow: oneRow,
  );
}

// Compatibility boundary for leaf widgets rendered without AppShell. The
// production desktop contract is defined by kDesktopViewMinimumSize instead.
const double _legacyUnscopedDesktopShellWidth = 1200;

bool supportsDesktopView(Size viewportSize) {
  return viewportSize.width >= kDesktopViewMinimumSize.width &&
      viewportSize.height >= kDesktopViewMinimumSize.height;
}

bool supportsMiniPlayer(Size viewportSize) {
  return viewportSize.width >= kDesktopMiniPlayerMinimumSize.width &&
      viewportSize.height >= kDesktopMiniPlayerMinimumSize.height;
}

/// Shared width buckets for non-desktop (phone/tablet) adaptive UI.
enum AdaptiveLayoutClass { phoneCompact, tabletMedium, tabletExpanded }

/// Shell composition buckets for non-desktop adaptive UI.
///
/// [sideStripNav] is the bottom-navigation shell with the bar moved into a
/// wide side system strip (the folded iPhone Duo cover), see
/// [resolveAdaptiveShellMode].
enum AdaptiveShellMode {
  phoneBottomNav,
  standardRail,
  compactWideLandscape,
  sideStripNav,
}

/// Shared adaptive context resolved once and consumed by shell composition.
class AdaptiveContext {
  const new({
    required this.desktopRuntime,
    required this.desktopWide,
    required this.desktopLayoutClass,
    required this.adaptiveLayoutClass,
    required this.adaptiveShellMode,
    required this.isPhoneFormFactor,
    required this.useDesktopShell,
    required this.useStandardRailNavigation,
    required this.useCompactWideLandscape,
    required this.useRailNavigation,
    this.useShortHeightChrome = false,
  });

  final bool desktopRuntime;
  final bool desktopWide;
  final DesktopLayoutClass desktopLayoutClass;
  final AdaptiveLayoutClass adaptiveLayoutClass;
  final AdaptiveShellMode adaptiveShellMode;
  final bool isPhoneFormFactor;
  final bool useDesktopShell;
  final bool useStandardRailNavigation;
  final bool useCompactWideLandscape;
  final bool useRailNavigation;

  /// A window shorter than [kAdaptiveMediumWidth] (the same 600 dp, read as a
  /// height) on a phone or tablet runtime: a landscape phone or a short
  /// split-screen window. Pages drop their title and merge their controls
  /// into one row to leave room for content. It follows the window, not the
  /// page, so it does not flip when the mini player or keyboard appears.
  final bool useShortHeightChrome;

  // Value equality lets [AdaptiveContextScope] notify dependents only when
  // the adaptive layout actually changes, not on every shell build.
  @override
  bool operator ==(Object other) =>
      other is AdaptiveContext &&
      other.desktopRuntime == desktopRuntime &&
      other.desktopWide == desktopWide &&
      other.desktopLayoutClass == desktopLayoutClass &&
      other.adaptiveLayoutClass == adaptiveLayoutClass &&
      other.adaptiveShellMode == adaptiveShellMode &&
      other.isPhoneFormFactor == isPhoneFormFactor &&
      other.useDesktopShell == useDesktopShell &&
      other.useStandardRailNavigation == useStandardRailNavigation &&
      other.useCompactWideLandscape == useCompactWideLandscape &&
      other.useRailNavigation == useRailNavigation &&
      other.useShortHeightChrome == useShortHeightChrome;

  @override
  int get hashCode => Object.hash(
    desktopRuntime,
    desktopWide,
    desktopLayoutClass,
    adaptiveLayoutClass,
    adaptiveShellMode,
    isPhoneFormFactor,
    useDesktopShell,
    useStandardRailNavigation,
    useCompactWideLandscape,
    useRailNavigation,
    useShortHeightChrome,
  );
}

/// Shared adaptive input policy resolved from [AdaptiveContext].
///
/// This keeps focus traversal, keyboard dismissal precedence, and pointer
/// affordance behavior deterministic across desktop and tablet widths.
class AdaptiveInputPolicy {
  const new({
    required this.enableDeterministicTraversal,
    required this.enableEscapeOverlayPriority,
    required this.enableDesktopPointerAffordances,
    required this.enableSecondaryClickMenus,
    required this.enableDesktopCommandShortcuts,
  });

  final bool enableDeterministicTraversal;
  final bool enableEscapeOverlayPriority;
  final bool enableDesktopPointerAffordances;
  final bool enableSecondaryClickMenus;
  final bool enableDesktopCommandShortcuts;

  @override
  bool operator ==(Object other) =>
      other is AdaptiveInputPolicy &&
      other.enableDeterministicTraversal == enableDeterministicTraversal &&
      other.enableEscapeOverlayPriority == enableEscapeOverlayPriority &&
      other.enableDesktopPointerAffordances ==
          enableDesktopPointerAffordances &&
      other.enableSecondaryClickMenus == enableSecondaryClickMenus &&
      other.enableDesktopCommandShortcuts == enableDesktopCommandShortcuts;

  @override
  int get hashCode => Object.hash(
    enableDeterministicTraversal,
    enableEscapeOverlayPriority,
    enableDesktopPointerAffordances,
    enableSecondaryClickMenus,
    enableDesktopCommandShortcuts,
  );
}

/// Provides a shared [AdaptiveContext] to descendants.
class AdaptiveContextScope extends InheritedWidget {
  const new({required this.adaptiveContext, required super.child, super.key});

  final AdaptiveContext adaptiveContext;

  static AdaptiveContext? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AdaptiveContextScope>()
        ?.adaptiveContext;
  }

  @override
  bool updateShouldNotify(covariant AdaptiveContextScope oldWidget) {
    return oldWidget.adaptiveContext != adaptiveContext;
  }
}

/// Provides a shared [AdaptiveInputPolicy] to descendants.
class AdaptiveInputPolicyScope extends InheritedWidget {
  const new({required this.policy, required super.child, super.key});

  final AdaptiveInputPolicy policy;

  static AdaptiveInputPolicy? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AdaptiveInputPolicyScope>()
        ?.policy;
  }

  @override
  bool updateShouldNotify(covariant AdaptiveInputPolicyScope oldWidget) {
    return oldWidget.policy != policy;
  }
}

/// Whether a secondary click opens the anchored context menu instead of the
/// bottom sheet. Falls back to [isDesktopRuntime] outside an
/// [AdaptiveInputPolicyScope] (isolated leaf components).
bool secondaryClickMenusEnabled(BuildContext context) =>
    AdaptiveInputPolicyScope.maybeOf(context)?.enableSecondaryClickMenus ??
    isDesktopRuntime;

/// Whether hover-only affordances (such as the album card Play button) show.
/// Same scope fallback as [secondaryClickMenusEnabled].
bool desktopPointerAffordancesEnabled(BuildContext context) =>
    AdaptiveInputPolicyScope.maybeOf(context)
        ?.enableDesktopPointerAffordances ??
    isDesktopRuntime;

/// Exposes the currently visible desktop navigation treatment to a workspace.
///
/// Desktop pages use this to avoid duplicating orientation chrome when the
/// persistent rail already has labels, while still providing a compact header
/// whenever the rail is icon-only.
class DesktopNavigationPresentationScope extends InheritedWidget {
  const new({required this.iconsOnly, required super.child, super.key});

  final bool iconsOnly;

  static bool iconsOnlyOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<
              DesktopNavigationPresentationScope
            >()
            ?.iconsOnly ??
        false;
  }

  @override
  bool updateShouldNotify(covariant DesktopNavigationPresentationScope old) {
    return old.iconsOnly != iconsOnly;
  }
}

/// Forces [isDesktopRuntime] in tests, which run on a desktop host.
@visibleForTesting
bool? debugDesktopRuntimeOverride;

bool get isDesktopRuntime {
  final override = debugDesktopRuntimeOverride;
  if (override != null) return override;
  if (kIsWeb) {
    return false;
  }
  return Platform.isMacOS || Platform.isWindows || Platform.isLinux;
}

DesktopLayoutClass resolveDesktopLayoutClass(double width) {
  if (width >= 1600) {
    return DesktopLayoutClass.ultraWideDesktop;
  }
  if (width >= 1008) {
    return DesktopLayoutClass.standardDesktop;
  }
  return DesktopLayoutClass.compactDesktop;
}

DesktopHeightClass resolveDesktopHeightClass(double height) {
  if (height >= kDesktopTallHeightFrom) {
    return DesktopHeightClass.tall;
  }
  if (height >= kDesktopShortHeightBelow) {
    return DesktopHeightClass.regular;
  }
  return DesktopHeightClass.short;
}

/// The [DesktopHeightClass] of the window hosting [context].
DesktopHeightClass desktopHeightClassOf(BuildContext context) =>
    resolveDesktopHeightClass(MediaQuery.sizeOf(context).height);

/// One line of [style] at the current text scale, for sizing fixed-height
/// desktop chrome that must not clip its text.
double scaledLineHeight(BuildContext context, TextStyle? style) =>
    MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) *
    (style?.height ?? 1.3);

/// Width breakpoints of [AdaptiveLayoutClass]: from [kAdaptiveMediumWidth] a
/// layout is a medium tablet, from [kAdaptiveExpandedWidth] an expanded one.
const double kAdaptiveMediumWidth = 600;
const double kAdaptiveExpandedWidth = 840;

AdaptiveLayoutClass resolveAdaptiveLayoutClass(double width) {
  if (width >= kAdaptiveExpandedWidth) {
    return AdaptiveLayoutClass.tabletExpanded;
  }
  if (width >= kAdaptiveMediumWidth) {
    return AdaptiveLayoutClass.tabletMedium;
  }
  return AdaptiveLayoutClass.phoneCompact;
}

/// Smallest side system inset that hosts the navigation pill: a 44 pt tap
/// target plus 2 pt each side. Ordinary portrait phones have none.
const double kSideStripMinInset = 48;

/// Top of the side strip kept clear for the status icons (camera, clock, wifi
/// end at about 151 pt on the Duo cover); the pill starts below it. Step 0 of
/// I29 measured that OS-level taps from 160 pt down reach the app.
const double kSideStripStatusReserve = 168;

/// Height of the collapsed mini player strip on phone shells.
const double kMiniPlayerHeight = 64;

/// The physical side of a side system strip: the side with the larger inset
/// (right on a tie), whatever the text direction, since the strip is hardware.
({bool onRight, double inset}) sideStripOf(EdgeInsets viewPadding) {
  final onRight = viewPadding.right >= viewPadding.left;
  return (
    onRight: onRight,
    inset: onRight ? viewPadding.right : viewPadding.left,
  );
}

/// Height of the navigation pill: four 52 dp tiles and 4 dp padding above
/// and below, the same icon rail the compact wide shell uses.
const double kSideStripPillHeight = 4 * 52 + 8;

AdaptiveShellMode resolveAdaptiveShellMode({
  required bool desktopRuntime,
  required Size viewportSize,
  required EdgeInsets safePadding,
}) {
  if (desktopRuntime) {
    return AdaptiveShellMode.standardRail;
  }

  final width = viewportSize.width;
  final height = viewportSize.height;
  final shortestSide = width < height ? width : height;
  final isPhoneFormFactor = shortestSide < kAdaptiveMediumWidth;
  final adaptiveClass = resolveAdaptiveLayoutClass(width);
  final isLandscape = width > height;

  if (!isPhoneFormFactor) {
    // Tablets are at least 600dp tall, which always fits the standard rail,
    // whatever their aspect ratio: a 16:9 tablet is still a tablet. Only a
    // short viewport (below) gets the compact icon rail.
    // 600-839 wide is always the bottom tabs.
    return adaptiveClass == AdaptiveLayoutClass.tabletExpanded
        ? AdaptiveShellMode.standardRail
        : AdaptiveShellMode.phoneBottomNav;
  }

  if (!isLandscape) {
    // A wide side system strip (the folded Duo cover) hosts the navigation
    // pill below its status icons, when the pill and a mini player fit the
    // height. In landscape such an inset is a notch or a nav bar: no pill.
    final stripInset = sideStripOf(safePadding).inset;
    final stripFits =
        height - safePadding.vertical >=
        kSideStripStatusReserve + kSideStripPillHeight + kMiniPlayerHeight + 16;
    return stripInset >= kSideStripMinInset && stripFits
        ? AdaptiveShellMode.sideStripNav
        : AdaptiveShellMode.phoneBottomNav;
  }

  const shellDestinationCount = 4;
  const navTileEstimatedHeight = 64.0;
  const reservedMiniPlayerHeight = 170.0;
  const railMiniPlayerGap = 6.0;
  const railCutoffSlack = 4.0;
  const phoneRailOuterVerticalPadding = 44.0;

  final estimatedRailHeight =
      height - safePadding.vertical - phoneRailOuterVerticalPadding;
  const minPhoneRailHeight =
      (shellDestinationCount * navTileEstimatedHeight) +
      (reservedMiniPlayerHeight + railMiniPlayerGap) +
      railCutoffSlack;

  // Too short for the standard rail: the compact icon rail, as long as the
  // window is at least medium wide (a squarish split window keeps the bottom
  // bar). Callers pass viewPadding so an open keyboard cannot flip the mode.
  if (estimatedRailHeight < minPhoneRailHeight) {
    return width >= kAdaptiveMediumWidth
        ? AdaptiveShellMode.compactWideLandscape
        : AdaptiveShellMode.phoneBottomNav;
  }

  return adaptiveClass == AdaptiveLayoutClass.tabletExpanded
      ? AdaptiveShellMode.standardRail
      : AdaptiveShellMode.phoneBottomNav;
}

/// The phone form factor rule: a non-desktop viewport whose shortest side is
/// under [kAdaptiveMediumWidth]. [AdaptiveContext.isPhoneFormFactor] and the
/// one-time Now Playing layout move read the same rule.
bool phoneFormFactorFor({required bool desktopRuntime, required Size size}) =>
    !desktopRuntime && size.shortestSide < kAdaptiveMediumWidth;

/// Body width under which Now Playing runs the phone-style body (portrait
/// tablets included): the layout picker, its preview and the screen all
/// retire Cover with What's Next there.
const double kNowPlayingPhoneBodyWidth = 760;

/// Cover with What's Next is retired wherever the phone-style body runs: phone
/// form factors and touch tablets narrower than [kNowPlayingPhoneBodyWidth].
/// One rule for the screen, the Appearance picker and its preview stage.
bool nowPlayingUpNextRetired(
  AdaptiveContext adaptive, {
  required double bodyWidth,
}) =>
    adaptive.isPhoneFormFactor ||
    (!adaptive.desktopRuntime && bodyWidth < kNowPlayingPhoneBodyWidth);

AdaptiveContext resolveAdaptiveContext({
  required bool desktopRuntime,
  required Size viewportSize,
  required EdgeInsets safePadding,
}) {
  final width = viewportSize.width;
  final adaptiveLayoutClass = resolveAdaptiveLayoutClass(width);

  // Phone/tablet composition remains size-first. Desktop runtimes deliberately
  // never inherit those shells: an undersized desktop window is handled by the
  // explicit Mini Player transition instead.
  final adaptiveShellMode = resolveAdaptiveShellMode(
    desktopRuntime: desktopRuntime,
    viewportSize: viewportSize,
    safePadding: safePadding,
  );
  final desktopLayoutClass = resolveDesktopLayoutClass(width);
  final isPhoneFormFactor = phoneFormFactorFor(
    desktopRuntime: desktopRuntime,
    size: viewportSize,
  );
  final desktopWide = desktopRuntime;
  final useDesktopShell = desktopRuntime;
  final useCompactWideLandscape =
      !useDesktopShell &&
      adaptiveShellMode == AdaptiveShellMode.compactWideLandscape;
  final useStandardRailNavigation =
      !useDesktopShell && adaptiveShellMode == AdaptiveShellMode.standardRail;
  final useRailNavigation =
      useStandardRailNavigation || useCompactWideLandscape;

  return AdaptiveContext(
    desktopRuntime: desktopRuntime,
    desktopWide: desktopWide,
    desktopLayoutClass: desktopLayoutClass,
    adaptiveLayoutClass: adaptiveLayoutClass,
    adaptiveShellMode: adaptiveShellMode,
    isPhoneFormFactor: isPhoneFormFactor,
    useDesktopShell: useDesktopShell,
    useStandardRailNavigation: useStandardRailNavigation,
    useCompactWideLandscape: useCompactWideLandscape,
    useRailNavigation: useRailNavigation,
    useShortHeightChrome:
        !desktopRuntime && viewportSize.height < kAdaptiveMediumWidth,
  );
}

AdaptiveInputPolicy resolveAdaptiveInputPolicy({
  required AdaptiveContext adaptiveContext,
}) {
  final enableDeterministicTraversal =
      adaptiveContext.desktopRuntime ||
      adaptiveContext.adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
  // A size check, not a platform check: a trackpad or mouse can be attached to
  // any tablet, and hover cannot fire without a pointer.
  final pointerAffordances =
      adaptiveContext.desktopRuntime || !adaptiveContext.isPhoneFormFactor;
  return AdaptiveInputPolicy(
    enableDeterministicTraversal: enableDeterministicTraversal,
    enableEscapeOverlayPriority: enableDeterministicTraversal,
    enableDesktopPointerAffordances: pointerAffordances,
    enableSecondaryClickMenus: pointerAffordances,
    enableDesktopCommandShortcuts:
        adaptiveContext.desktopRuntime || !adaptiveContext.isPhoneFormFactor,
  );
}

/// Returns the current [AdaptiveContext] from scope when available.
///
/// Falls back to the legacy size-gated host resolution when a screen is
/// rendered outside [AdaptiveContextScope] (for example direct component
/// tests).
///
/// Production routes are hosted by [AppShell], which always installs the
/// authoritative runtime scope. Keeping the unscoped behavior compatible with
/// isolated leaf components prevents them from silently adopting the complete
/// desktop workspace without its host. Callers that intentionally exercise the
/// new desktop contract can pass [desktopRuntimeOverride] or install an
/// [AdaptiveContextScope].
AdaptiveContext resolveAdaptiveContextFor(
  BuildContext context, {
  bool? desktopRuntimeOverride,
}) {
  final scopedContext = AdaptiveContextScope.maybeOf(context);
  if (scopedContext != null) {
    return scopedContext;
  }

  final mediaQuery = MediaQuery.maybeOf(context);
  if (mediaQuery == null) {
    throw FlutterError(
      'resolveAdaptiveContextFor requires MediaQuery when '
      'AdaptiveContextScope is unavailable.',
    );
  }

  final desktopRuntime =
      desktopRuntimeOverride ??
      (isDesktopRuntime &&
          mediaQuery.size.width >= _legacyUnscopedDesktopShellWidth);
  return resolveAdaptiveContext(
    desktopRuntime: desktopRuntime,
    viewportSize: mediaQuery.size,
    safePadding: mediaQuery.viewPadding,
  );
}

/// The right system inset (a status strip beside the iPhone Duo cover screen)
/// that a widget floating at the right edge must clear. The compact wide
/// landscape shell already pads its content by that inset, so it adds none.
double rightSystemInsetFor(BuildContext context) =>
    resolveAdaptiveContextFor(context).useCompactWideLandscape
    ? 0
    : MediaQuery.paddingOf(context).right;

/// The right system inset the shell's `SafeArea` consumed for the page below
/// (it removes the inset from `MediaQuery` too, so nothing else tells a page
/// it sits beside one). A control hugging the page's right edge is then flush
/// with the system strip, so it keeps a gap there.
class ConsumedRightInset extends InheritedWidget {
  const new({
    required this.inset,
    required super.child,
    this.leftInset = 0,
    super.key,
  });

  final double inset;

  /// The left inset the shell consumed for the page: nonzero only where no
  /// rail sits on that side (a left notch beside a bottom-nav page).
  final double leftInset;

  /// True beside a system strip the shell already cleared; false on an
  /// ordinary phone, unscoped, and under the compact wide shell (which pads
  /// its content itself and consumes the inset from `MediaQuery.padding`).
  static bool of(BuildContext context) =>
      (context
              .dependOnInheritedWidgetOfExactType<ConsumedRightInset>()
              ?.inset ??
          0) >
      0;

  @override
  bool updateShouldNotify(ConsumedRightInset oldWidget) =>
      inset != oldWidget.inset || leftInset != oldWidget.leftInset;
}

/// The horizontal sides of the page that border a bare system inset: a notch
/// or status strip band with the scaffold's own background, not a rail or a
/// sidebar. A full-bleed backdrop fades out towards such a side instead of
/// ending in a hard line next to the band.
({bool left, bool right}) bareSideInsetsOf(BuildContext context) {
  if (resolveAdaptiveContextFor(context).useCompactWideLandscape) {
    // The shell pads the whole row by the insets and removes them from
    // `padding` below it, so read `viewPadding`: the side away from the rail
    // borders the band.
    final padding = MediaQuery.viewPaddingOf(context);
    final ltr = Directionality.of(context) == TextDirection.ltr;
    return (left: !ltr && padding.left > 0, right: ltr && padding.right > 0);
  }
  final shellInset = context
      .dependOnInheritedWidgetOfExactType<ConsumedRightInset>();
  return (
    left: (shellInset?.leftInset ?? 0) > 0,
    right: (shellInset?.inset ?? 0) > 0,
  );
}
