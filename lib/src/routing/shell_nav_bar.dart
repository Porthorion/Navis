import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// The shell's bottom navigation: Material's [NavigationBar] (semantics, focus
/// order, keys) in one of the two [NavBarStyle]s and one of three label modes.
/// A null [style] is the bottom-nav tablet bar, unchanged: the Material default
/// size, only the selected label.
///
/// The bar's own height is the style's `slotHeight` (it adds the system
/// bottom inset itself, or the floating bar does), so the scaffold's measured
/// bar height is the one number the page, the sheet and the notices follow.
class ShellNavBar extends StatelessWidget {
  const new({
    required this.style,
    required this.shape,
    this.labels = 'labels',
    this.merged = false,
    this.collapse,
    this.surfaceRadius = 0,
    this.playerRow = 0,
    this.presence,
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
    super.key,
  });

  final NavBarStyle? style;

  /// Floating Shape key: the floating bar's corners.
  final String shape;

  /// One of `AppSettingsModel.floatingNavLabelModes`: `labels` under every
  /// icon, `icons` for icons with a dot, `classic` for a label under the
  /// current page only.
  final String labels;

  /// Drawn as the nav row of the merged object (see [navBarGeometry]).
  final bool merged;

  /// Floating bar only, Hide on Scroll: 0 whole, 1 gone. The capsule's top edge
  /// comes down to its bottom edge and clips the still icons on the way.
  final Animation<double>? collapse;

  /// With [collapse]: the merged object's corner radius, and the player row
  /// (dp at [presence] 1) above this bar, so the clip is the object's shape.
  final double surfaceRadius;
  final double playerRow;
  final ValueListenable<double>? presence;
  final int selectedIndex;
  final List<NavigationDestination> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final style = this.style;
    final reduce = MotionPolicy.of(context).reduceMotion;
    // null keeps Flutter's default indicator motion.
    final motion = reduce ? Duration.zero : null;
    // No tap flash: Material draws it in the indicator's shape, which touches
    // the edge of the shorter bars. A transparent overlay colour is not enough,
    // Android's sparkle ignores it. Focus and hover are highlights, not splashes.
    final theme = Theme.of(context)
        .copyWith(splashFactory: NoSplash.splashFactory);
    if (style == null) {
      return Theme(
        data: theme,
        child: NavigationBar(
          animationDuration: motion,
          // A native iPhone tab bar is 49 pt; the Material 80 pt default looks
          // oversized there.
          height: theme.platform == TargetPlatform.iOS ? 64 : null,
          selectedIndex: selectedIndex,
          labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          onDestinationSelected: onSelected,
          destinations: destinations,
        ),
      );
    }
    final noLabels = labels == 'icons';
    final geometry = navBarGeometry(style, iconsOnly: noLabels, merged: merged);
    final bar = NavigationBar(
      animationDuration: motion,
      height: geometry.barHeight,
      selectedIndex: selectedIndex,
      labelBehavior: noLabels
          ? NavigationDestinationLabelBehavior.alwaysHide
          : labels == 'classic'
          ? NavigationDestinationLabelBehavior.onlyShowSelected
          : NavigationDestinationLabelBehavior.alwaysShow,
      onDestinationSelected: onSelected,
      destinations: noLabels
          ? <NavigationDestination>[
              for (final d in destinations)
                NavigationDestination(
                  icon: d.icon,
                  selectedIcon: _DottedIcon(d.selectedIcon ?? d.icon),
                  label: d.label,
                ),
            ]
          : destinations,
    );
    if (style == NavBarStyle.docked) return Theme(data: theme, child: bar);
    final padding = MediaQuery.paddingOf(context);
    Widget capsule = MiniDockCard(
      radius: navCapsuleRadius(shape, geometry.barHeight),
      // The floating bar clears the system inset itself, not the bar inside.
      child: MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        removeLeft: true,
        removeRight: true,
        child: Theme(
          data: theme.copyWith(
            navigationBarTheme: NavigationBarTheme.of(context).copyWith(
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
            ),
          ),
          child: bar,
        ),
      ),
    );
    if (collapse case final collapse?) {
      capsule = ClipRRect(
        key: const ValueKey<String>('navCollapseClip'),
        clipper: _CollapseClipper(
          collapse,
          radius: surfaceRadius,
          playerRow: playerRow,
          presence: presence,
        ),
        child: capsule,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        geometry.side + padding.left,
        0,
        geometry.side + padding.right,
        geometry.bottomClear + padding.bottom,
      ),
      child: capsule,
    );
  }
}

/// What is left of the capsule [hidden] of the way into its bottom edge,
/// rounded like the merged object around it: its bottom corners, and its top
/// corners only as far as no player row sits above.
class _CollapseClipper extends CustomClipper<RRect> {
  _CollapseClipper(
    this.hidden, {
    required this.radius,
    required this.playerRow,
    required this.presence,
  }) : super(reclip: Listenable.merge(<Listenable?>[hidden, presence]));

  final Animation<double> hidden;
  final double radius;
  final double playerRow;
  final ValueListenable<double>? presence;

  @override
  RRect getClip(Size size) {
    // Whole: nothing to clip, and a label touching a corner keeps its pixels.
    if (hidden.value == 0) return RRect.fromRectXY(Offset.zero & size, 0, 0);
    final player = playerRow * (presence?.value ?? 0);
    final top = size.height * hidden.value;
    final r = math.min(radius, (player + size.height - top) / 2);
    final bottom = Radius.circular(r);
    final upper = Radius.circular(math.max(0, r - player));
    return RRect.fromLTRBAndCorners(
      0,
      top,
      size.width,
      size.height,
      topLeft: upper,
      topRight: upper,
      bottomLeft: bottom,
      bottomRight: bottom,
    );
  }

  @override
  bool shouldReclip(_CollapseClipper old) =>
      old.hidden != hidden ||
      old.radius != radius ||
      old.playerRow != playerRow ||
      old.presence != presence;
}

/// The icon with a dot under it: Icon Only's mark of the current page.
class _DottedIcon extends StatelessWidget {
  const new(this.icon);

  final Widget icon;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        icon,
        const SizedBox(height: 2),
        Container(
          key: const ValueKey<String>('navIconOnlyDot'),
          width: 4,
          height: 4,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}
