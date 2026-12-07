import 'package:material_ui/material_ui.dart';
import 'package:navis/src/routing/app_routes.dart';

/// Desktop windows from this width show Settings as an index beside the open
/// page. It follows the window, not the page body, so the layout does not flip
/// when the sidebar widens or a side panel docks.
const double kSettingsTwoPaneDesktopMin = 950;

/// Touch windows (landscape tablets) need this much width for two panes.
const double kSettingsTwoPaneTouchMin = 1100;

/// Width of the category index in the left pane.
const double kSettingsIndexWidth = 280;

/// Space between the index and the page.
const double kSettingsPaneGap = 32;

/// Widest the index and page together grow; the rest is margin.
const double kSettingsPaneMaxWidth = 1440;

/// Whether Settings shows an index beside the page. Narrower windows push full
/// screen pages, as on a phone.
bool settingsTwoPane({
  required bool desktopShell,
  required bool phoneFormFactor,
  required bool landscape,
  required double windowWidth,
}) => desktopShell
    ? windowWidth >= kSettingsTwoPaneDesktopMin
    : !phoneFormFactor && landscape && windowWidth >= kSettingsTwoPaneTouchMin;

/// The space around the two panes: 48 on desktop windows of 1200 or more,
/// otherwise 32.
double settingsPaneGutter({
  required bool desktopShell,
  required double windowWidth,
}) => desktopShell && windowWidth >= 1200 ? 48 : 32;

/// The index row that [location] belongs to: the Settings page whose location
/// it is or lies under, Shortcuts under Desktop, and Playback for the root and
/// for pages that have no row of their own (a cast device). Null outside
/// Settings.
SettingsPage? settingsPageAt(Uri location) {
  final path = location.path;
  if (path != AppRoutes.settings &&
      !path.startsWith('${AppRoutes.settings}/')) {
    return null;
  }
  for (final page in SettingsPage.values) {
    final base = page.location;
    if (path == base || path.startsWith('$base/')) {
      return page == SettingsPage.shortcuts ? SettingsPage.desktop : page;
    }
  }
  return SettingsPage.playback;
}

/// Marks the subtree of the page column in two-pane Settings: pages and the
/// Settings root read it to know the index is beside them.
class SettingsPaneScope extends InheritedWidget {
  const new({required super.child, super.key});

  static SettingsPaneScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsPaneScope>();

  @override
  bool updateShouldNotify(SettingsPaneScope oldWidget) => false;
}
