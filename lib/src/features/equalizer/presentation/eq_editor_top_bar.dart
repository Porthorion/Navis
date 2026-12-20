import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/preset_picker.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';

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
    this.onSaveAsNew,
    this.inline = false,
    this.undoTooltip,
    this.redoTooltip,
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

  /// Null hides Discard Draft in the ⋮ menu beside Save.
  final VoidCallback? onDiscardDraft;

  /// Null hides Save as New… in the ⋮ menu (built-in presets: Save is it).
  final VoidCallback? onSaveAsNew;

  /// Inside the desktop page card: no Close button (the card footer ends the
  /// session), so the title starts at the edge.
  final bool inline;

  /// Tooltips that carry the keyboard shortcut (the inline editor); null keeps
  /// the plain Undo and Redo labels.
  final String? undoTooltip;
  final String? redoTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
    final close = inline
        ? null
        : IconButton(
            key: const ValueKey('eq-editor-close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onClose,
            icon: const Icon(Icons.close),
          );
    final closeWidth = inline ? 0 : 48;
    final lead = inline ? 0.0 : 8.0;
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
      padding: EdgeInsetsDirectional.only(
        start: inline ? 0 : 4,
        end: inline ? 0 : 8,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          // The mode label wraps to two lines but never shrinks: a slot fits
          // it when no word breaks and no third line is needed.
          final modeLabel = eqModeLabel(AppLocalizations.of(context)!, mode);
          // Text merges bold into its style under Android/iOS Bold Text.
          final labelStyle = MediaQuery.boldTextOf(context)
              ? theme.textTheme.labelLarge?.merge(
                  const TextStyle(fontWeight: FontWeight.bold),
                )
              : theme.textTheme.labelLarge;
          final scaler = MediaQuery.textScalerOf(context);
          T measure<T>(
            String text,
            T Function(TextPainter) read, {
            int? maxLines,
            double maxWidth = double.infinity,
          }) {
            final painter = TextPainter(
              text: TextSpan(text: text, style: labelStyle),
              textDirection: Directionality.of(context),
              textScaler: scaler,
              maxLines: maxLines,
            )..layout(maxWidth: maxWidth);
            try {
              return read(painter);
            } finally {
              painter.dispose();
            }
          }

          double textWidth(String text) => measure(text, (p) => p.width);
          final widest = modeLabel
              .split(' ')
              .map(textWidth)
              .reduce((a, b) => a > b ? a : b);
          bool pickerFits(double slot) {
            final room = slot - EqModeSelector.chromeWidth;
            return room >= widest &&
                !measure(
                  modeLabel,
                  (p) => p.didExceedMaxLines,
                  maxLines: 2,
                  maxWidth: room,
                );
          }

          final oneLine = textWidth(modeLabel) + EqModeSelector.chromeWidth;
          final menuWidth = onDiscardDraft == null && onSaveAsNew == null
              ? 0
              : 48;
          final saveWidth = saveLabel == null ? 0 : 48;
          // Undo, Redo, Save and the menu, or Cancel and Done.
          final iconActions = editingNumber ? 168 : 96 + saveWidth + menuWidth;
          // The labelled Save is its text and padding, not an icon button.
          final labelledActions = saveLabel == null
              ? iconActions
              : iconActions - 48 + textWidth(saveLabel!) + 56;
          // Large text, a phone narrower than the one-row bar needs, or a
          // picker slot too narrow for its widest word.
          final twoRows =
              scale > 1.3 ||
              width < 360 ||
              !pickerFits(width - closeWidth - iconActions);
          // The picker's own row when the actions leave it too little room.
          final threeRows =
              twoRows && !editingNumber && !pickerFits(width - 8 - iconActions);
          // Room for the Save label next to the title, and for the picker to
          // stay on one line; the overflow menu takes another button's width.
          final labelled =
              !twoRows &&
              width - menuWidth >= 380 * scale &&
              width - closeWidth - labelledActions >= oneLine;
          final actions = _actions(context, labelled: labelled);
          if (twoRows) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ?close,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [?eyebrowText, title],
                      ),
                    ),
                  ],
                ),
                if (threeRows) ...[
                  Row(
                    children: [
                      SizedBox(width: lead),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: modeButton,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: actions,
                  ),
                ] else
                  Row(
                    children: [
                      SizedBox(width: lead),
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
              ?close,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsetsDirectional.only(start: lead),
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
        tooltip: undoTooltip ?? l10n.eqUndo,
        onPressed: canUndo ? onUndo : null,
        icon: const Icon(Icons.undo),
      ),
      IconButton(
        key: const ValueKey('eq-redo'),
        tooltip: redoTooltip ?? l10n.eqRedo,
        onPressed: canRedo ? onRedo : null,
        icon: const Icon(Icons.redo),
      ),
      if (saveLabel != null)
        ...presetSaveButtons(
          context,
          saveLabel: saveLabel!,
          saveKey: const ValueKey('eq-save'),
          onSave: onSave,
          iconSave: !labelled,
        ),
      if (onDiscardDraft != null || onSaveAsNew != null)
        EqSaveMenu(
          buttonKey: const ValueKey('eq-draft-menu'),
          onSaveAsNew: onSaveAsNew,
          onDiscardDraft: onDiscardDraft,
        ),
    ];
  }
}

/// The ⋮ menu beside Save: "Save as New…" and "Discard Draft", each only with
/// its callback.
class EqSaveMenu extends StatelessWidget {
  const new({
    required this.buttonKey,
    this.onSaveAsNew,
    this.onDiscardDraft,
    super.key,
  });

  final Key buttonKey;
  final VoidCallback? onSaveAsNew;
  final VoidCallback? onDiscardDraft;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return MenuAnchor(
      builder: (context, menu, _) => IconButton(
        key: buttonKey,
        tooltip: MaterialLocalizations.of(context).showMenuTooltip,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_vert),
      ),
      menuChildren: [
        if (onSaveAsNew != null)
          MenuItemButton(
            key: const ValueKey('eq-save-as-new'),
            leadingIcon: const Icon(Icons.add),
            onPressed: onSaveAsNew,
            child: Text('${l10n.eqSaveAs}…'),
          ),
        if (onDiscardDraft != null)
          MenuItemButton(
            key: const ValueKey('eq-discard-draft'),
            leadingIcon: const Icon(Icons.delete_outline),
            onPressed: onDiscardDraft,
            child: Text(l10n.eqDiscardDraft),
          ),
      ],
    );
  }
}
