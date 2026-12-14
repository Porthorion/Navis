import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// The editor's one compact top bar: Close, the preset name with the editing
/// mode under it, then Undo, Redo and Save. While a number is being typed,
/// Cancel and Done take the trailing slot. Large text splits it into two rows.
class EqEditorTopBar extends StatelessWidget {
  const new({
    required this.name,
    this.eyebrow,
    required this.mode,
    required this.modes,
    required this.onMode,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    required this.saveLabel,
    required this.onSave,
    required this.editingNumber,
    required this.onCancelNumber,
    required this.onDoneNumber,
    required this.onClose,
    required this.onDiscardDraft,
    super.key,
  });

  final String name;

  /// A line above the name ("Editing preset"), or null.
  final String? eyebrow;
  final EqMode mode;
  final List<EqMode> modes;
  final ValueChanged<EqMode> onMode;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;

  /// Null hides Save; [onSave] null keeps it visible but unavailable.
  final String? saveLabel;
  final VoidCallback? onSave;
  final bool editingNumber;
  final VoidCallback onCancelNumber;
  final VoidCallback onDoneNumber;
  final VoidCallback onClose;

  /// Null hides the overflow menu that holds Discard Draft.
  final VoidCallback? onDiscardDraft;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
    final close = IconButton(
      key: const ValueKey('eq-editor-close'),
      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
      onPressed: onClose,
      icon: const Icon(Icons.close),
    );
    final title = Tooltip(
      message: name,
      child: Text(
        name,
        key: const ValueKey('eq-editor-title'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium,
      ),
    );
    final eyebrowText = eyebrow == null
        ? null
        : Text(
            eyebrow!,
            key: const ValueKey('eq-editor-eyebrow'),
            // Wraps for a long name; large text has no height to spare.
            maxLines: scale > 1.3 ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          );
    final modeButton = EqModeSelector(
      mode: mode,
      modes: modes,
      onChanged: editingNumber ? null : onMode,
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4, end: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Large text, or a phone narrower than the one-row bar needs.
          final twoRows = scale > 1.3 || constraints.maxWidth < 360;
          // Room for the Save label next to the title; the overflow menu
          // takes another button's width.
          final labelled =
              !twoRows &&
              constraints.maxWidth - (onDiscardDraft == null ? 0 : 48) >=
                  380 * scale;
          final actions = _actions(context, labelled: labelled);
          if (twoRows) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    close,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [?eyebrowText, title],
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 8),
                    // The mode is locked while a number is typed: its room
                    // goes to Cancel and Done.
                    if (editingNumber)
                      // Cancel and Done shrink to fit instead of overflowing
                      // at the narrowest width and largest text.
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Row(children: actions),
                        ),
                      )
                    else ...[
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: modeButton,
                        ),
                      ),
                      ...actions,
                    ],
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              close,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [?eyebrowText, title],
                      ),
                    ),
                    modeButton,
                  ],
                ),
              ),
              ...actions,
            ],
          );
        },
      ),
    );
  }

  List<Widget> _actions(BuildContext context, {required bool labelled}) {
    final l10n = AppLocalizations.of(context)!;
    if (editingNumber) {
      return [
        TextButton(
          key: const ValueKey('eq-number-cancel'),
          onPressed: onCancelNumber,
          child: Text(l10n.eqCancel),
        ),
        const SizedBox(width: 8),
        FilledButton(
          key: const ValueKey('eq-number-done'),
          onPressed: onDoneNumber,
          child: Text(l10n.eqDone),
        ),
      ];
    }
    return [
      IconButton(
        key: const ValueKey('eq-undo'),
        tooltip: l10n.eqUndo,
        onPressed: canUndo ? onUndo : null,
        icon: const Icon(Icons.undo),
      ),
      IconButton(
        key: const ValueKey('eq-redo'),
        tooltip: l10n.eqRedo,
        onPressed: canRedo ? onRedo : null,
        icon: const Icon(Icons.redo),
      ),
      if (saveLabel != null && labelled)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: FilledButton.icon(
            key: const ValueKey('eq-save'),
            style: NavisColorStyleData.playStyleOf(context),
            onPressed: onSave,
            icon: const Icon(Icons.save_outlined),
            label: Text(
              saveLabel!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        )
      else if (saveLabel != null)
        IconButton.filled(
          key: const ValueKey('eq-save'),
          style: NavisColorStyleData.playStyleOf(context),
          tooltip: saveLabel,
          onPressed: onSave,
          icon: const Icon(Icons.save_outlined),
        ),
      if (onDiscardDraft != null)
        PopupMenuButton<String>(
          key: const ValueKey('eq-draft-menu'),
          tooltip: MaterialLocalizations.of(context).showMenuTooltip,
          onSelected: (_) => onDiscardDraft!(),
          itemBuilder: (context) => [
            PopupMenuItem<String>(
              value: 'discard',
              key: const ValueKey('eq-discard-draft'),
              child: Text(l10n.eqDiscardDraft),
            ),
          ],
        ),
    ];
  }
}
