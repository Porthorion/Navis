import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// Search field above a filterable list (Queue, Downloaded and Playlists).
class ListFilterField extends StatelessWidget {
  const new({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClear,
    this.dense = false,
    this.alignWithContent = false,
    this.fieldKey,
    this.focusNode,
    this.autofocus = false,
    this.closeAlways = false,
    this.pill = false,
    this.inDock = false,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final bool dense;
  final bool autofocus;

  /// Shows the close button while the field is empty too, for a field that
  /// [onClear] dismisses (the Library toolbar's search).
  final bool closeAlways;

  /// Rounds the field with the control radius (a pill in Rounded) instead of
  /// the medium one.
  final bool pill;

  /// Sits inside a `DockFieldCard`: the card supplies the fill and the inset,
  /// so the field has neither (the row stays at least 48 dp tall).
  final bool inDock;

  /// Insets by `ContentLayout.padding` (the Library grids' inset) instead of a
  /// fixed 12, so the field lines up with the chips and cards below it.
  final bool alignWithContent;

  /// Keys the [TextField], so a parent that moves the field keeps its focus.
  final Key? fieldKey;

  /// Lets a parent focus the field.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    if (inDock || !alignWithContent || dense) return _field(context, 12);
    return LayoutBuilder(
      builder: (context, constraints) =>
          _field(context, ContentLayout.padding(constraints.maxWidth)),
    );
  }

  Widget _field(BuildContext context, double inset) {
    final shape = NavisShapeData.of(context);
    final radius = pill ? shape.controlAll : shape.mdAll;
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide.none,
    );
    return Padding(
      padding: dense || inDock
          ? EdgeInsets.zero
          : EdgeInsets.fromLTRB(inset, 8, inset, 4),
      child: TextField(
        key: fieldKey,
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        onChanged: onChanged,
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: closeAlways || controller.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                  onPressed: onClear,
                )
              : null,
          filled: !inDock,
          fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: dense ? 10 : 14,
          ),
        ),
      ),
    );
  }
}

/// The empty state of a filtered list: no match for [query], with a way back.
class FilterNoResults extends StatelessWidget {
  const new({super.key, required this.query, required this.onClear});

  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return EmptyState(
      title: l10n.libraryFilterNoResults(query),
      subtitle: l10n.libraryFilterNoResultsSubtitle,
      icon: Icons.search_off,
      action: FilledButton.tonalIcon(
        style: NavisColorStyleData.tonalStyleOf(context),
        key: const ValueKey<String>('filterClearAction'),
        onPressed: onClear,
        icon: const Icon(Icons.filter_alt_off_outlined),
        label: Text(l10n.libraryClearFiltersAction),
      ),
    );
  }
}

/// The typed search of a list, applied after a short pause like the other
/// searches that query the database (each keystroke would re-read the list).
/// Pair with a [ListFilterField] using [search], [onSearchChanged] and
/// [clearSearch]; the list follows [query].
mixin DebouncedSearch<T extends StatefulWidget> on State<T> {
  final TextEditingController search = TextEditingController();
  Timer? _debounce;

  /// The search text the list currently follows.
  String query = '';

  void onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => query = search.text.trim());
    });
    // Shows the clear button at once.
    setState(() {});
  }

  void clearSearch() {
    _debounce?.cancel();
    search.clear();
    setState(() => query = '');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    search.dispose();
    super.dispose();
  }
}
