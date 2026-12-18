import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/library_section_navigation_scope.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// A filter the page applies, listed under the toolbar so a shortened list is
/// never unexplained. [onRemove] switches it off.
class LibraryActiveFilter {
  const new({required this.label, required this.onRemove, this.key});

  final String label;
  final VoidCallback onRemove;
  final Key? key;
}

/// The one toolbar row of a touch Library page: the page's count on the left,
/// the search icon and the page's [actions] (view switch, filters funnel,
/// add) on the right. The search icon turns the row into a field; a non-empty
/// query keeps it open. Active [filters] show as removable chips beneath.
///
/// The page owns [controller] (its text outlives this widget), so the field
/// opens at once when the page already holds a query. A null [controller]
/// means the page has nothing to search: no icon, and the field closes.
class LibraryToolbar extends StatefulWidget {
  const new({
    super.key,
    this.count,
    this.controller,
    this.hint = '',
    this.onChanged,
    this.onClear,
    this.actions = const <Widget>[],
    this.filters = const <LibraryActiveFilter>[],
    this.inset,
    this.listRowsWhenNarrow = false,
    this.onCountTap,
    this.countExpanded = false,
    this.countKey,
  });

  /// The count line ("412 albums"); null hides it.
  final String? count;

  /// Turns the count line into a toggle (Downloaded: "214 songs · 6.2 GB"
  /// opens the storage breakdown); [countExpanded] flips its chevron.
  final VoidCallback? onCountTap;
  final bool countExpanded;
  final Key? countKey;

  /// The start inset; null follows [ContentLayout.padding], like a grid. Pass
  /// 16 above rows that sit on the fixed list inset (the artists list).
  final double? inset;

  /// The page shows list rows on the fixed 16 inset below
  /// [kAdaptiveMediumWidth] (and a grid or wide layout above it): the toolbar
  /// then starts at 16 only while the pane is narrow. Same width test as the
  /// page's list/grid switch, so the form factor never decides it.
  final bool listRowsWhenNarrow;
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;

  /// Buttons right of the search icon, in focus order.
  final List<Widget> actions;
  final List<LibraryActiveFilter> filters;

  @override
  State<LibraryToolbar> createState() => _LibraryToolbarState();
}

class _LibraryToolbarState extends State<LibraryToolbar> {
  // Keeps the field's focus when a rotation rebuilds the row.
  final _fieldKey = GlobalKey();
  late bool _open = widget.controller?.text.isNotEmpty ?? false;

  // Only the search icon pulls focus (and the keyboard): a field restored
  // from a held query stays unfocused.
  bool _focusOnOpen = false;

  @override
  void didUpdateWidget(LibraryToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A page with nothing to search closes the field; content that returns
    // must not reopen an empty one.
    if (widget.controller == null) _open = false;
  }

  void _close() {
    widget.onClear?.call();
    setState(() {
      _open = false;
      _focusOnOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = widget.controller;
    final open = _open && controller != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset =
            widget.inset ??
            (widget.listRowsWhenNarrow &&
                    constraints.maxWidth < kAdaptiveMediumWidth
                ? 16.0
                : ContentLayout.padding(constraints.maxWidth));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              // The icon buttons carry 12 dp of their own at the trailing edge.
              padding: EdgeInsetsDirectional.only(
                start: inset,
                end: math.max(0, inset - 12),
              ),
              // At least 48, growing with the text scale so a large field is
              // never clipped.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: open
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 12),
                        child: ListFilterField(
                          controller: controller,
                          hint: widget.hint,
                          dense: true,
                          autofocus: _focusOnOpen,
                          closeAlways: true,
                          fieldKey: _fieldKey,
                          onChanged: widget.onChanged ?? (_) {},
                          onClear: _close,
                        ),
                      )
                    : Row(
                        children: <Widget>[
                          Expanded(
                            child: LibraryCountLine(
                              key: widget.countKey,
                              text: widget.count ?? '',
                              onTap: widget.count == null
                                  ? null
                                  : widget.onCountTap,
                              expanded: widget.countExpanded,
                              minHeight: 48,
                            ),
                          ),
                          if (controller != null)
                            IconButton(
                              tooltip: l10n.librarySearchPageAction,
                              icon: const Icon(Icons.search),
                              onPressed: () => setState(() {
                                _open = true;
                                _focusOnOpen = true;
                              }),
                            ),
                          ...widget.actions,
                        ],
                      ),
              ),
            ),
            if (widget.filters.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, 4),
                child: Wrap(
                  spacing: 8,
                  children: <Widget>[
                    for (final filter in widget.filters)
                      InputChip(
                        key: filter.key,
                        label: Text(filter.label),
                        visualDensity: VisualDensity.compact,
                        onDeleted: filter.onRemove,
                        deleteButtonTooltipMessage: MaterialLocalizations.of(
                          context,
                        ).deleteButtonTooltip,
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The count line of a Library page. With [onTap] it is a button (a chevron
/// shows [expanded]) that opens something under the toolbar; [minHeight] gives
/// a touch row its 48 dp target.
class LibraryCountLine extends StatelessWidget {
  const new({
    super.key,
    required this.text,
    this.onTap,
    this.expanded = false,
    this.minHeight = 0,
  });

  final String text;
  final VoidCallback? onTap;
  final bool expanded;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(color: color),
    );
    if (onTap == null) return label;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        button: true,
        expanded: expanded,
        excludeSemantics: true,
        label: text,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(NavisRadius.sm),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(child: label),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: color,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop list pages stop here and centre: the toolbar and the list under it
/// line up on wide windows. Grids add columns instead and use the full width.
const double kLibraryDesktopMaxWidth = 1200;

/// A Library page on desktop: the per-page toolbar (title and count left, a
/// search field and the page's [actions] right) over [child]. A page whose
/// content is a list ([capWidth]) is capped at [kLibraryDesktopMaxWidth] and
/// centred; a grid page spans the window, its toolbar on the grid's inset.
///
/// The field shares [controller] with the page, which reads it like the touch
/// field. Text typed on the page (type-to-filter, [typedQuery]) is mirrored
/// into the field; editing the field takes the query over from it
/// ([onClearTyped]).
class LibraryDesktopPage extends StatefulWidget {
  const new({
    super.key,
    required this.title,
    required this.controller,
    required this.hint,
    required this.typedQuery,
    required this.onChanged,
    required this.onClear,
    required this.onClearTyped,
    required this.child,
    this.count,
    this.actions = const <Widget>[],
    this.inset,
    this.capWidth = false,
    this.onCountTap,
    this.countExpanded = false,
    this.countKey,
  });

  final String title;

  /// See [LibraryToolbar.onCountTap].
  final VoidCallback? onCountTap;
  final bool countExpanded;
  final Key? countKey;

  /// True when [child] is a list: the page stops at [kLibraryDesktopMaxWidth]
  /// and centres.
  final bool capWidth;

  /// The start inset; null follows [ContentLayout.padding] (see
  /// [LibraryToolbar.inset]).
  final double? inset;

  /// The count line ("412 albums"); null hides it.
  final String? count;
  final TextEditingController controller;
  final String hint;

  /// The page's type-to-filter query ('' when none).
  final String typedQuery;
  final ValueChanged<String> onChanged;

  /// Clears the field's text and the typed query.
  final VoidCallback onClear;

  /// Drops the typed query when the field takes over.
  final VoidCallback onClearTyped;

  /// Controls right of the field, in focus order.
  final List<Widget> actions;
  final Widget child;

  @override
  State<LibraryDesktopPage> createState() => _LibraryDesktopPageState();
}

class _LibraryDesktopPageState extends State<LibraryDesktopPage> {
  @override
  void initState() {
    super.initState();
    // A page mounted by a page switch shows the query already filtering it.
    final typed = widget.typedQuery;
    if (typed.isNotEmpty && widget.controller.text != typed) {
      widget.controller.value = TextEditingValue(
        text: typed,
        selection: TextSelection.collapsed(offset: typed.length),
      );
    }
  }

  @override
  void didUpdateWidget(LibraryDesktopPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final typed = widget.typedQuery;
    final previous = oldWidget.typedQuery;
    if (typed == previous) return;
    // After the frame: the field's own listeners must not rebuild mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = widget.controller;
      if (typed.isNotEmpty) {
        controller.value = TextEditingValue(
          text: typed,
          selection: TextSelection.collapsed(offset: typed.length),
        );
      } else if (controller.text == previous) {
        // Cleared from the page; a field the person edited keeps its text.
        // The page reads the field now, so it rebuilds without the query.
        controller.clear();
        widget.onChanged('');
      }
      setState(() {});
    });
  }

  void _changed(String text) {
    if (widget.typedQuery.isNotEmpty) widget.onClearTyped();
    widget.onChanged(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The old Library bar (sidebar without sections, or icons only) already
    // names the page.
    final showTitle =
        LibrarySectionNavigationScope.sidebarShowsSections(context) &&
        !DesktopNavigationPresentationScope.iconsOnlyOf(context);
    final count = widget.count;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        key: const ValueKey<String>('libraryDesktopPage'),
        constraints: BoxConstraints(
          maxWidth: widget.capWidth ? kLibraryDesktopMaxWidth : double.infinity,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            LayoutBuilder(
              builder: (context, constraints) => Padding(
                padding: EdgeInsets.symmetric(
                  horizontal:
                      widget.inset ??
                      ContentLayout.padding(constraints.maxWidth),
                  vertical: 8,
                ),
                child: Wrap(
                  key: const ValueKey<String>('libraryDesktopToolbar'),
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 8,
                  children: <Widget>[
                    if (showTitle || count != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          if (showTitle)
                            Text(
                              widget.title,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          if (showTitle && count != null)
                            const SizedBox(width: 12),
                          if (count != null)
                            LibraryCountLine(
                              key: widget.countKey,
                              text: count,
                              onTap: widget.onCountTap,
                              expanded: widget.countExpanded,
                            ),
                        ],
                      ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        SizedBox(
                          width: 260,
                          child: ListFilterField(
                            controller: widget.controller,
                            hint: widget.hint,
                            dense: true,
                            onChanged: _changed,
                            onClear: widget.onClear,
                          ),
                        ),
                        ...widget.actions,
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: widget.child),
          ],
        ),
      ),
    );
  }
}

/// A Liked or Downloaded pill of the desktop toolbar: accent while on.
class LibraryFilterPill extends StatelessWidget {
  const new({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: onChanged,
      showCheckmark: false,
      avatar: Icon(selected ? selectedIcon : icon, size: 18),
    );
  }
}

/// The count line of a Library page; null while loading, and for an empty
/// page, whose empty state says so.
String? libraryCountLabel(String Function(int count) format, int? count) =>
    count == null || count == 0 ? null : format(count);
