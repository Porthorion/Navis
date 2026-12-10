import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/routing/content_layout.dart';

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
  });

  /// The count line ("412 albums"); null hides it.
  final String? count;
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

  void _close() {
    widget.onClear?.call();
    setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final controller = widget.controller;
    final open = _open && controller != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = ContentLayout.padding(constraints.maxWidth);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              // The icon buttons carry 12 dp of their own at the trailing edge.
              padding: EdgeInsetsDirectional.only(
                start: inset,
                end: math.max(0, inset - 12),
              ),
              child: SizedBox(
                height: 48,
                child: open
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 12),
                        child: ListFilterField(
                          controller: controller,
                          hint: widget.hint,
                          dense: true,
                          autofocus: true,
                          closeAlways: true,
                          fieldKey: _fieldKey,
                          onChanged: widget.onChanged ?? (_) {},
                          onClear: _close,
                        ),
                      )
                    : Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              widget.count ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (controller != null)
                            IconButton(
                              tooltip: l10n.librarySearchPageAction,
                              icon: const Icon(Icons.search),
                              onPressed: () => setState(() => _open = true),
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

/// The count line of a Library page; null while loading, and for an empty
/// page, whose empty state says so.
String? libraryCountLabel(String Function(int count) format, int? count) =>
    count == null || count == 0 ? null : format(count);
