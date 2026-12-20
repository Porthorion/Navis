import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// The shell's bottom navigation: Material's [NavigationBar] (semantics, focus
/// order, keys) in one of the three [NavBarStyle]s. A null [style] is the
/// bottom-nav tablet bar, unchanged: the Material default size, only the
/// selected label.
///
/// The bar's own height is the style's `slotHeight` (it adds the system
/// bottom inset itself, or the capsule does), so the scaffold's measured bar
/// height is the one number the page, the sheet and the notices follow.
class ShellNavBar extends StatelessWidget {
  const new({
    required this.style,
    required this.shape,
    this.iconsOnly = false,
    this.merged = false,
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
    super.key,
  });

  final NavBarStyle? style;

  /// Floating Shape key: the capsule's corners.
  final String shape;

  /// The capsule's Icons Only label mode ([NavBarStyle.iconOnly] always is).
  final bool iconsOnly;

  /// Drawn as the nav row of the merged object (see [navBarGeometry]).
  final bool merged;
  final int selectedIndex;
  final List<NavigationDestination> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final style = this.style;
    final reduce = MotionPolicy.of(context).reduceMotion;
    // null keeps Flutter's default indicator motion.
    final motion = reduce ? Duration.zero : null;
    if (style == null) {
      return NavigationBar(
        animationDuration: motion,
        // A native iPhone tab bar is 49 pt; the Material 80 pt default looks
        // oversized there.
        height: Theme.of(context).platform == TargetPlatform.iOS ? 64 : null,
        selectedIndex: selectedIndex,
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        onDestinationSelected: onSelected,
        destinations: destinations,
      );
    }
    final noLabels =
        style == NavBarStyle.iconOnly ||
        (style == NavBarStyle.capsule && iconsOnly);
    final geometry = navBarGeometry(
      style,
      iconsOnly: iconsOnly,
      merged: merged,
    );
    final bar = NavigationBar(
      animationDuration: motion,
      height: geometry.barHeight,
      selectedIndex: selectedIndex,
      labelBehavior: noLabels
          ? NavigationDestinationLabelBehavior.alwaysHide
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
    if (style == NavBarStyle.slim) {
      return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant
                  .withValues(alpha: 0.5),
            ),
          ),
        ),
        child: bar,
      );
    }
    if (style == NavBarStyle.iconOnly) return bar;
    final padding = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        geometry.side + padding.left,
        0,
        geometry.side + padding.right,
        geometry.bottomClear + padding.bottom,
      ),
      child: MiniDockCard(
        radius: navCapsuleRadius(shape, geometry.barHeight),
        // The capsule clears the system inset itself, not the bar inside.
        child: MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          removeLeft: true,
          removeRight: true,
          child: Theme(
            data: Theme.of(context).copyWith(
              navigationBarTheme: NavigationBarTheme.of(context).copyWith(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
              ),
            ),
            child: bar,
          ),
        ),
      ),
    );
  }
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
