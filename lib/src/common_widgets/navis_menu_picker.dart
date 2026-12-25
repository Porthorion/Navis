import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// One choice of a [NavisMenuPicker].
@immutable
class NavisMenuOption<T> {
  const new({
    required this.value,
    required this.label,
    this.icon,
    this.mirrorIcon = false,
    this.enabled = true,
    this.disabledReason,
    this.key,
  });

  final T value;
  final String label;

  /// Leading icon of the menu row (and of the trigger while selected, when the
  /// picker has no icon of its own).
  final IconData? icon;

  /// Draws [icon] flipped left to right.
  final bool mirrorIcon;

  /// A disabled option stays listed, with a block icon whose tooltip is
  /// [disabledReason].
  final bool enabled;
  final String? disabledReason;
  final Key? key;
}

/// How a [NavisMenuPicker] looks closed.
enum NavisMenuPickerStyle {
  /// A tonal chip-shaped pill reading "Label: Value ▾".
  pill,

  /// A filled 56 dp field with the label above the value, like a text field.
  field,
}

/// The app's picker for a choice that changes the view in place (a sort, an
/// equalizer or speed preset): a tonal trigger that opens an app-style menu.
/// A choice that changes a *setting* opens the choice sheet instead
/// (`showSettingsChoiceSheet`).
///
/// The menu is a [MenuAnchor] (the same panel the Library filter and page
/// picker use), at least as wide as the trigger when [expand] is set, scrolling
/// past [menuHeight]. The current option is checked.
class NavisMenuPicker<T> extends StatelessWidget {
  const new({
    required this.options,
    required this.value,
    required this.onSelected,
    this.label,
    this.valueLabel,
    this.icon,
    this.style = NavisMenuPickerStyle.pill,
    this.expand = false,
    this.enabled = true,
    this.menuHeight = 320,
    this.semanticsLabel,
    super.key,
  });

  final List<NavisMenuOption<T>> options;

  /// The selected option's value; null selects none and shows [valueLabel].
  final T? value;
  final ValueChanged<T> onSelected;

  /// The trigger's prefix ("Sort") or, for [NavisMenuPickerStyle.field], the
  /// small label above the value.
  final String? label;

  /// Overrides the shown value, for a value that is not an option ("Custom").
  final String? valueLabel;

  /// Leading icon of the trigger; the selected option's icon when null.
  final IconData? icon;
  final NavisMenuPickerStyle style;

  /// Fills the available width instead of hugging the text.
  final bool expand;
  final bool enabled;
  final double menuHeight;

  /// Defaults to "label: value".
  final String? semanticsLabel;

  NavisMenuOption<T>? get _selected =>
      options.where((o) => o.value == value).firstOrNull;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shown = valueLabel ?? _selected?.label ?? '';
    final description =
        semanticsLabel ?? (label == null ? shown : '$label: $shown');
    final field = style == NavisMenuPickerStyle.field;
    return LayoutBuilder(
      builder: (context, constraints) {
        final anchorWidth = (expand || field) && constraints.hasBoundedWidth
            ? constraints.maxWidth
            : null;
        // The menu panel scrolls on its own; without this it would share the
        // page route's primary controller with the lists under the trigger.
        return PrimaryScrollController.none(
          child: MenuAnchor(
            alignmentOffset: const Offset(0, NavisSpace.xxs),
            style: MenuStyle(
              minimumSize: WidgetStatePropertyAll<Size>(
                Size(anchorWidth ?? 200, 0),
              ),
              maximumSize: WidgetStatePropertyAll<Size>(
                Size(double.infinity, menuHeight),
              ),
              backgroundColor: WidgetStatePropertyAll<Color>(
                colors.surfaceContainerHigh,
              ),
              shape: WidgetStatePropertyAll<OutlinedBorder>(
                NavisShapeData.of(context).lgShape,
              ),
            ),
            menuChildren: <Widget>[
              for (final option in options) _item(context, option, anchorWidth),
            ],
            builder: (context, controller, _) {
              void toggle() =>
                  controller.isOpen ? controller.close() : controller.open();
              return Semantics(
                container: true,
                button: true,
                enabled: enabled,
                label: description,
                onTap: enabled ? toggle : null,
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: enabled ? 1 : 0.5,
                    child: _trigger(
                      context,
                      shown: shown,
                      onTap: enabled ? toggle : null,
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _leadingIcon(IconData data, {required bool mirror, Color? color}) {
    final glyph = Icon(data, size: 20, color: color);
    return mirror ? Transform.flip(flipX: true, child: glyph) : glyph;
  }

  Widget _item(
    BuildContext context,
    NavisMenuOption<T> option,
    double? minWidth,
  ) {
    final colors = Theme.of(context).colorScheme;
    final selected = option.value == value;
    return MenuItemButton(
      key: option.key,
      leadingIcon: option.icon == null
          ? null
          : _leadingIcon(option.icon!, mirror: option.mirrorIcon),
      trailingIcon: selected
          ? const Icon(Icons.check, size: 20)
          : option.enabled
          ? null
          : Tooltip(
              message: option.disabledReason ?? '',
              child: const Icon(Icons.block, size: 18),
            ),
      // Rows span the menu, so the whole width is a tap target.
      style: ButtonStyle(
        minimumSize: minWidth == null
            ? null
            : WidgetStatePropertyAll<Size>(Size(minWidth, 48)),
        foregroundColor: selected
            ? WidgetStatePropertyAll<Color>(colors.primary)
            : null,
        iconColor: selected
            ? WidgetStatePropertyAll<Color>(colors.primary)
            : null,
      ),
      onPressed: option.enabled ? () => onSelected(option.value) : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: Text(option.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Widget _trigger(
    BuildContext context, {
    required String shown,
    required VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shape = NavisShapeData.of(context);
    final field = style == NavisMenuPickerStyle.field;
    final leading = icon ?? _selected?.icon;
    final chevron = Icon(
      Icons.keyboard_arrow_down_rounded,
      size: 24,
      color: colors.onSurfaceVariant,
    );
    final Widget text;
    if (field) {
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (label != null)
            Text(
              label!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          Text(
            shown,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge,
          ),
        ],
      );
    } else {
      text = Text.rich(
        TextSpan(
          children: <InlineSpan>[
            if (label != null)
              TextSpan(
                text: '$label: ',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            TextSpan(
              text: shown,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        // A full-width pill (a preset name) may wrap to three lines.
        maxLines: expand ? 3 : 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelLarge?.copyWith(color: colors.onSurface),
      );
    }
    return Material(
      color: colors.surfaceContainerHighest,
      shape: field ? shape.mdShape : shape.controlShape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: field
                ? 56
                : expand
                ? 48
                : 40,
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              NavisSpace.md,
              NavisSpace.xxs,
              NavisSpace.xs,
              NavisSpace.xxs,
            ),
            child: Row(
              mainAxisSize: expand || field
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: <Widget>[
                if (leading != null && !field) ...<Widget>[
                  _leadingIcon(
                    leading,
                    color: colors.primary,
                    mirror: icon == null && (_selected?.mirrorIcon ?? false),
                  ),
                  const SizedBox(width: NavisSpace.sm),
                ],
                if (expand || field)
                  Expanded(child: text)
                else
                  Flexible(child: text),
                chevron,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
