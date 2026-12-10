import 'package:material_ui/material_ui.dart';
import 'package:navis/src/routing/app_routes.dart';

/// Desktop windows from this width show Settings as an index beside the open
/// page. It follows the window, not the page body, so the layout does not flip
/// when the sidebar widens or a side panel docks.
const double kSettingsTwoPaneDesktopMin = 950;

/// Touch windows (tablets, any orientation) need this much width for two
/// panes: the smallest iPad portrait. Phones and Split View push.
const double kSettingsTwoPaneTouchMin = 744;

/// Width of the category index in the left pane.
const double kSettingsIndexWidth = 280;

/// Space between the index and the page.
const double kSettingsPaneGap = 32;

/// Inset around the page column on the desktop shell: the panel is flush to
/// the sidebar, the navigator starts and ends this far from it and the window.
const double kSettingsPaneInset = 24;

/// Gutter around the floating index on touch windows.
const double kSettingsPaneTouchGutter = 32;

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

/// A long page is split into fixed [kSettingsColumnWidth] columns,
/// [kSettingsColumnGap] apart: two when the page area (the page column minus
/// its two 24 paddings) holds them, three from [kSettingsThreeColumnsMin].
const double kSettingsColumnWidth = 560;
const double kSettingsColumnGap = 48;
const double kSettingsThreeColumnsMin = 1900;

/// Width of a single-column page in the pane, left-aligned in its column.
const double kSettingsPageMeasure = 720;

/// Width cap of a page outside the pane (a pushed page on a narrow window).
const double kSettingsPageMaxWidth = 1040;

/// Whether Settings shows an index beside the page. Narrower windows push full
/// screen pages, as on a phone.
bool settingsTwoPane({
  required bool desktopShell,
  required bool phoneFormFactor,
  required double windowWidth,
}) => desktopShell
    ? windowWidth >= kSettingsTwoPaneDesktopMin
    : !phoneFormFactor && windowWidth >= kSettingsTwoPaneTouchMin;

/// The pane's geometry for a branch body [body] wide: the page column beside
/// the index (the navigator), and the preview column's width (null: the
/// preview is a band, see [kSettingsPreviewBandBelow], or the options would
/// drop below [kSettingsOptionsMin]).
({double pageColumn, double? previewColumn}) settingsPaneLayout({
  required double body,
  required bool desktopShell,
}) {
  final pageColumn = desktopShell
      ? body - kSettingsIndexWidth - 2 * kSettingsPaneInset
      : body -
            2 * kSettingsPaneTouchGutter -
            kSettingsIndexWidth -
            kSettingsPaneGap;
  final fitsColumn =
      pageColumn - kSettingsPaneGap - kSettingsPreviewColumnMin >=
      kSettingsOptionsMin;
  return (
    pageColumn: pageColumn,
    previewColumn: body < kSettingsPreviewBandBelow || !fitsColumn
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

/// How many columns a long page splits into in the pane: 1, 2 or 3 fixed
/// [kSettingsColumnWidth] columns by the page area (the page column minus its
/// two 24 paddings). 1 outside the pane.
int settingsColumnCount(BuildContext context) {
  final area =
      (SettingsPaneScope.maybeOf(context)?.pageColumn ?? 0) -
      2 * kSettingsPaneInset;
  if (area >= kSettingsThreeColumnsMin) return 3;
  return area >= 2 * kSettingsColumnWidth + kSettingsColumnGap ? 2 : 1;
}

/// Whether [SettingsColumns] splits a page ([settingsColumnCount] >= 2).
bool settingsTwoColumns(BuildContext context) =>
    settingsColumnCount(context) >= 2;

/// Marks where a long page's sections break into the next column. Put the
/// markers in the children passed to [SettingsColumns.split]; [columns] is the
/// column counts the marker applies to ({2}: only when the page is split in
/// two; {2, 3}: in two and three). [crossAxisAlignment] is the alignment of
/// all columns. The page passes `fill: settingsTwoColumns(context)` to its
/// [SettingsPageWidth], so the columns share the whole page column.
///
/// ponytail: the break is hand-picked by content weight; measure heights if
/// the pages change often.
class SettingsColumnBreak extends SizedBox {
  const new({
    this.columns = const <int>{2},
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
    super.key,
  }) : super.shrink();

  final Set<int> columns;
  final CrossAxisAlignment crossAxisAlignment;
}

/// Side-by-side [columns] of a long page: fixed [kSettingsColumnWidth] boxes,
/// start-aligned, with any slack on the end side. Each is its own focus group,
/// so Tab finishes one column before the next.
class SettingsColumns extends StatelessWidget {
  const new _({required this.columns, required this.crossAxisAlignment});

  final List<List<Widget>> columns;
  final CrossAxisAlignment crossAxisAlignment;

  /// [children] as they are, or in a wide pane ([settingsColumnCount] n >= 2)
  /// one [SettingsColumns] split at the [SettingsColumnBreak]s whose set holds
  /// n. If those are not n - 1 markers the page falls back to its two-column
  /// breaks; with no valid breaks, or one column, the page is one column.
  /// Markers are always removed. Narrow lists are untouched, so a lazy
  /// `ListView` stays lazy.
  static List<Widget> split(BuildContext context, List<Widget> children) {
    if (!children.any((w) => w is SettingsColumnBreak)) return children;
    var n = settingsColumnCount(context);
    List<int> cuts(int n) => <int>[
      for (var i = 0; i < children.length; i++)
        if (children[i] case SettingsColumnBreak(:final columns)
            when columns.contains(n))
          i,
    ];
    var at = n < 2 ? const <int>[] : cuts(n);
    if (n >= 2 && at.length != n - 1) {
      n = 2;
      at = cuts(2);
    }
    if (n < 2 || at.length != n - 1) {
      return <Widget>[
        for (final w in children)
          if (w is! SettingsColumnBreak) w,
      ];
    }
    return <Widget>[
      SettingsColumns._(
        columns: <List<Widget>>[
          for (var k = 0; k < n; k++)
            <Widget>[
              for (
                var i = k == 0 ? 0 : at[k - 1] + 1;
                i < (k == n - 1 ? children.length : at[k]);
                i++
              )
                if (children[i] is! SettingsColumnBreak) children[i],
            ],
        ],
        crossAxisAlignment:
            (children[at.first] as SettingsColumnBreak).crossAxisAlignment,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> children) => SizedBox(
      width: kSettingsColumnWidth,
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
        for (var k = 0; k < columns.length; k++) ...<Widget>[
          if (k > 0) const SizedBox(width: kSettingsColumnGap),
          column(columns[k]),
        ],
      ],
    );
  }
}

/// The measure of a Settings page: [kSettingsPageMeasure] left-aligned in the
/// pane (the whole page column when [fill], for a page with a preview
/// column or one split by [SettingsColumns]), a centred [kSettingsPageMaxWidth] outside it.
/// A [maxWidth] overrides both: the page is centred at that measure, in the
/// pane or not (Downloads uses 1200).
class SettingsPageWidth extends StatelessWidget {
  const new({required this.child, this.fill = false, this.maxWidth, super.key});

  final Widget child;
  final bool fill;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    if (maxWidth case final width?) {
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: child,
        ),
      );
    }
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
