import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// Sidebar style selector, plus the auto-hide switch when `onAutohideChanged`
/// is given.
/// Shown on the Desktop settings page. Default is the 240 sidebar, Icons the
/// 72 rail; a stored `comfortable` (the retired Large style) reads as Default.
class DesktopNavbarSettings extends StatelessWidget {
  const new({
    required this.currentStyle,
    required this.onStyleChanged,
    this.autohideEnabled = false,
    this.onAutohideChanged,
  });

  final String currentStyle;
  final ValueChanged<String> onStyleChanged;

  /// The auto-hide switch shows only when [onAutohideChanged] is given.
  final bool autohideEnabled;
  final ValueChanged<bool>? onAutohideChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selected = currentStyle == 'icons' ? 'icons' : 'compact';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            l10n.desktopNavbarStyleLabel,
            style: theme.textTheme.titleSmall?.copyWith(
              color: colorScheme.primary,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: <Widget>[
              _DesktopChoiceButton(
                label: l10n.desktopNavbarStyleDefault,
                icon: Icons.view_compact_alt_outlined,
                selected: selected == 'compact',
                onPressed: () => onStyleChanged('compact'),
              ),
              const SizedBox(width: 8),
              _DesktopChoiceButton(
                label: l10n.desktopNavbarStyleIcons,
                icon: Icons.more_vert_rounded,
                selected: selected == 'icons',
                onPressed: () => onStyleChanged('icons'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            l10n.desktopNavbarStyleSub,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (onAutohideChanged != null)
          NavisSwitchListTile(
            title: Text(l10n.desktopNavbarAutohideLabel),
            subtitle: Text(l10n.desktopNavbarAutohideSub),
            value: autohideEnabled,
            onChanged: onAutohideChanged,
          ),
      ],
    );
  }
}

/// Docked or Floating choice for the Queue and Info side panel, same layout
/// as the navigation style block.
class DesktopSidePanelSettings extends StatelessWidget {
  const new({required this.currentStyle, required this.onStyleChanged});

  final String currentStyle;
  final ValueChanged<String> onStyleChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final floating = currentStyle == 'floating';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            l10n.desktopSidePanelStyleLabel,
            style: theme.textTheme.titleSmall?.copyWith(
              color: colorScheme.primary,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: <Widget>[
              _DesktopChoiceButton(
                label: l10n.desktopSidePanelStyleDocked,
                icon: Icons.vertical_split_outlined,
                selected: !floating,
                onPressed: () => onStyleChanged('docked'),
              ),
              const SizedBox(width: 8),
              _DesktopChoiceButton(
                label: l10n.desktopSidePanelStyleFloating,
                icon: Icons.layers_outlined,
                selected: floating,
                onPressed: () => onStyleChanged('floating'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            l10n.desktopSidePanelStyleSub,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// One half of a two-button choice row on the Desktop settings page.
class _DesktopChoiceButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    return Expanded(
      child: SizedBox(
        height: 48,
        child: FilledButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            backgroundColor: selected
                ? colorStyle.tonalControlFill(colorScheme)
                : colorScheme.surfaceContainerLow,
            foregroundColor: selected
                ? colorStyle.onTonalControlFill(colorScheme)
                : colorScheme.onSurfaceVariant,
            shape: NavisShapeData.of(context).mdShape,
          ),
        ),
      ),
    );
  }
}
