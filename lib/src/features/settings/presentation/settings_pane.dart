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

/// Below this body width (the window minus the navigation) a page's section
/// preview is a band above the options; from it, a column beside them. A
/// 1280 desktop with the full sidebar (body 1040) gets the band.
const double kSettingsPreviewBandBelow = 1100;

/// Narrowest and widest the preview column gets; options keep at least
/// [kSettingsOptionsMin] beside it.
const double kSettingsPreviewColumnMin = 240;
const double kSettingsPreviewColumnMax = 360;
const double kSettingsOptionsMin = 480;

/// Height of the preview column's frame (its natural height; it is pinned
/// because it sits beside the scrolling options).
const double kSettingsPreviewColumnHeight = 260;

/// A long page in a page column this wide splits into two columns, a gap
/// of [kSettingsColumnGap] apart.
const double kSettingsColumnsMin = 1100;
const double kSettingsColumnGap = 48;

/// Width of a single-column page in the pane, left-aligned in its column.
const double kSettingsPageMeasure = 720;

/// Width cap of a page outside the pane (a pushed page on a narrow window).
const double kSettingsPageMaxWidth = 1040;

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

/// The pane's geometry for a branch body [body] wide: the gutter, the page
/// column beside the index, and the preview column's width (null: the preview
/// is a band, see [kSettingsPreviewBandBelow]).
({double gutter, double pageColumn, double? previewColumn}) settingsPaneLayout({
  required double body,
  required bool desktopShell,
  required double windowWidth,
}) {
  final gutter = settingsPaneGutter(
    desktopShell: desktopShell,
    windowWidth: windowWidth,
  );
  final group = (body - 2 * gutter).clamp(0.0, kSettingsPaneMaxWidth);
  final pageColumn = group - kSettingsIndexWidth - kSettingsPaneGap;
  return (
    gutter: gutter,
    pageColumn: pageColumn,
    previewColumn: body < kSettingsPreviewBandBelow
        ? null
        : (pageColumn - kSettingsPaneGap - kSettingsOptionsMin).clamp(
            kSettingsPreviewColumnMin,
            kSettingsPreviewColumnMax,
          ),
  );
}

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
/// Settings root read it to know the index is beside them. [previewColumn] is
/// the width of the section preview's column, or null for the band.
class SettingsPaneScope extends InheritedWidget {
  const new({
    required this.pageColumn,
    required this.previewColumn,
    required super.child,
    super.key,
  });

  /// The width of the page column beside the index.
  final double pageColumn;

  final double? previewColumn;

  static SettingsPaneScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsPaneScope>();

  @override
  bool updateShouldNotify(SettingsPaneScope oldWidget) =>
      pageColumn != oldWidget.pageColumn ||
      previewColumn != oldWidget.previewColumn;
}

/// Whether [context] is a page beside the index. The index is the way back
/// there, so first-level pages leave out their back arrow.
bool settingsInPane(BuildContext context) =>
    SettingsPaneScope.maybeOf(context) != null;

/// Whether the page column is wide enough for [SettingsColumns] to split.
bool settingsTwoColumns(BuildContext context) =>
    (SettingsPaneScope.maybeOf(context)?.pageColumn ?? 0) >=
    kSettingsColumnsMin;

/// Marks where a long page's sections break into a second column. Put one in
/// the children passed to [SettingsColumns.split]; [crossAxisAlignment] is
/// the alignment of both columns. The page passes
/// `fill: settingsTwoColumns(context)` to its [SettingsPageWidth], so the two
/// columns share the whole page column.
///
/// ponytail: the break is hand-picked by content weight; measure heights if
/// the pages change often.
class SettingsColumnBreak extends SizedBox {
  const new({this.crossAxisAlignment = CrossAxisAlignment.stretch, super.key})
    : super.shrink();

  final CrossAxisAlignment crossAxisAlignment;
}

/// Two side-by-side columns of a long page, [left] and [right]. Each is its
/// own focus group, so Tab finishes the left column before the right.
class SettingsColumns extends StatelessWidget {
  const new _({
    required this.left,
    required this.right,
    required this.crossAxisAlignment,
  });

  final List<Widget> left;
  final List<Widget> right;
  final CrossAxisAlignment crossAxisAlignment;

  /// [children] as they are, or in a wide pane ([settingsTwoColumns]) one
  /// [SettingsColumns] split at their [SettingsColumnBreak]. Narrow lists are
  /// untouched, so a lazy `ListView` stays lazy.
  static List<Widget> split(BuildContext context, List<Widget> children) {
    final at = children.indexWhere((w) => w is SettingsColumnBreak);
    if (at < 0) return children;
    final marker = children[at] as SettingsColumnBreak;
    if (!settingsTwoColumns(context)) {
      return <Widget>[...children]..removeAt(at);
    }
    return <Widget>[
      SettingsColumns._(
        left: children.sublist(0, at),
        right: children.sublist(at + 1),
        crossAxisAlignment: marker.crossAxisAlignment,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> children) => Expanded(
      child: FocusTraversalGroup(
        child: Column(
          crossAxisAlignment: crossAxisAlignment,
          children: children,
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        column(left),
        const SizedBox(width: kSettingsColumnGap),
        column(right),
      ],
    );
  }
}

/// The measure of a Settings page: [kSettingsPageMeasure] left-aligned in the
/// pane (the whole page column when [fill], for a page with a preview
/// column or one split by [SettingsColumns]), a centred [kSettingsPageMaxWidth] outside it.
class SettingsPageWidth extends StatelessWidget {
  const new({required this.child, this.fill = false, super.key});

  final Widget child;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    if (!settingsInPane(context)) {
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsPageMaxWidth),
          child: child,
        ),
      );
    }
    return fill
        ? child
        : Align(
            alignment: AlignmentDirectional.topStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kSettingsPageMeasure),
              child: child,
            ),
          );
  }
}
