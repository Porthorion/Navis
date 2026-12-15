import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';

/// One option of a [showSettingsChoiceSheet] radio list.
class SettingsChoice<T> {
  const new(this.value, this.label, {this.subtitle, this.enabled = true});

  final T value;
  final String label;
  final String? subtitle;

  /// A disabled choice shows but cannot be picked.
  final bool enabled;
}

/// Asks for one of [choices] in a radio list: a bottom sheet on a phone, a
/// popover next to [anchor] on a wide window. Resolves the picked value, [current]
/// when it is tapped again, or null when dismissed. Each choice is keyed
/// `'$keyPrefix-${choice.value}'`.
Future<T?> showSettingsChoiceSheet<T>({
  required BuildContext anchor,
  required String title,
  required T current,
  required List<SettingsChoice<T>> choices,
  String? description,
  String keyPrefix = 'settings-choice',
}) {
  return showNavisModalSheet<T>(
    context: anchor,
    anchorContext: anchor,
    isScrollControlled: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                child: Text(title, style: theme.textTheme.titleMedium),
              ),
              if (description != null)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                  child: Text(
                    description,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              RadioGroup<T>(
                groupValue: current,
                // Tapping the current choice just closes the sheet.
                onChanged: (value) =>
                    Navigator.pop(sheetContext, value ?? current),
                child: Column(
                  children: <Widget>[
                    for (final choice in choices)
                      RadioListTile<T>(
                        key: ValueKey<String>('$keyPrefix-${choice.value}'),
                        contentPadding: const EdgeInsetsDirectional.symmetric(
                          horizontal: 16,
                        ),
                        toggleable: true,
                        enabled: choice.enabled,
                        value: choice.value,
                        title: Text(choice.label),
                        subtitle: choice.subtitle == null
                            ? null
                            : Text(choice.subtitle!),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A settings row that shows the current choice and opens
/// [showSettingsChoiceSheet] on tap; [onChanged] gets a different pick.
///
/// The current label is the subtitle. With a [subtitle] (a hint) the label
/// moves to the trailing edge, beside the chevron. [description] is the
/// sheet's own line.
class SettingsChoiceRow<T> extends StatelessWidget {
  const new({
    required this.title,
    required this.current,
    required this.choices,
    required this.onChanged,
    this.currentLabel,
    this.subtitle,
    this.description,
    this.leading,
    required this.searchItem,
    this.keyPrefix = 'settings-choice',
    this.enabled = true,
    this.contentPadding = const EdgeInsetsDirectional.symmetric(horizontal: 16),
    super.key,
  });

  final String title;
  final T current;
  final List<SettingsChoice<T>> choices;
  final ValueChanged<T> onChanged;

  /// The label of [current] when it is none of [choices] (a stored value the
  /// list no longer offers).
  final String? currentLabel;
  final String? subtitle;
  final String? description;
  final Widget? leading;

  /// The Settings search row this one is, or an explicit `null` for a row
  /// that is deliberately not searchable.
  final SettingsSearchItem? searchItem;
  final String keyPrefix;

  /// False dims the row to 50%, out of reach and announced disabled under
  /// [title] with its current value (the row's own node would still read as
  /// enabled).
  final bool enabled;
  final EdgeInsetsGeometry contentPadding;

  /// The label of [current], as the row shows it.
  String get valueLabel =>
      currentLabel ??
      choices.where((c) => c.value == current).firstOrNull?.label ??
      '$current';

  @override
  Widget build(BuildContext context) {
    final label = valueLabel;
    // A hint keeps the title's block; the label sits at the trailing edge, or
    // under the hint at large text so the hint keeps its width.
    final labelBelow =
        subtitle != null && MediaQuery.textScalerOf(context).scale(1) > 1.3;
    // A Builder: the desktop popover anchors to this row.
    final row = Builder(
      builder: (rowContext) => ListTile(
        contentPadding: contentPadding,
        leading: leading,
        title: Text(title),
        subtitle: switch ((subtitle, labelBelow)) {
          (null, _) => Text(label),
          (final hint?, false) => Text(hint),
          (final hint?, true) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(hint),
              Text(
                label,
                style: Theme.of(rowContext).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(rowContext).colorScheme.onSurface,
                ),
              ),
            ],
          ),
        },
        trailing: subtitle == null || labelBelow
            ? const Icon(Icons.chevron_right)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    label,
                    style: Theme.of(rowContext).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(rowContext).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
        onTap: () async {
          final picked = await showSettingsChoiceSheet<T>(
            anchor: rowContext,
            title: title,
            description: description,
            current: current,
            choices: choices,
            keyPrefix: keyPrefix,
          );
          if (picked != null && picked != current) onChanged(picked);
        },
      ),
    );
    final shown = enabled
        ? row
        : Semantics(
            container: true,
            enabled: false,
            label: title,
            value: label,
            hint: subtitle,
            child: ExcludeSemantics(
              child: ExcludeFocus(
                child: IgnorePointer(child: Opacity(opacity: 0.5, child: row)),
              ),
            ),
          );
    return searchItem == null
        ? shown
        : SettingsSearchTarget(
            item: searchItem!,
            chooses: (opt) =>
                choices.any((c) => c.label == opt) ? opt : null,
            child: shown,
          );
  }
}
