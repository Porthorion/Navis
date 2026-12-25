import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/navis_menu_picker.dart';

/// One choice in a [PresetPicker].
@immutable
class PresetPickerEntry {
  const new({
    required this.id,
    required this.label,
    this.icon,
    this.mirrorIcon = false,
    this.enabled = true,
    this.disabledReason,
  });

  final String id;
  final String label;

  /// Leading icon; the picker's own `icon` when null.
  final IconData? icon;

  /// Draws the leading icon flipped left to right.
  final bool mirrorIcon;

  /// A disabled entry stays listed, with [disabledReason] as the tooltip of
  /// its block icon.
  final bool enabled;
  final String? disabledReason;
}

/// Every string a [PresetPicker] shows, so callers keep their own wording.
@immutable
class PresetPickerLabels {
  const new({
    required this.picker,
    required this.custom,
    required this.actions,
    required this.saveNew,
    required this.rename,
    required this.delete,
    required this.deleteConfirm,
    required this.nameField,
    required this.renameTitle,
    required this.cancel,
    required this.save,
    required this.deleteAction,
    required this.discard,
    required this.discardTitle,
    required this.discardConfirm,
  });

  /// The picker's label ("Preset: Flat").
  final String picker;

  /// The entry shown while the values match no preset.
  final String custom;

  /// Tooltip of the ⋮ button.
  final String actions;
  final String saveNew;
  final String renameTitle;
  final String nameField;

  /// Menu items that act on a named preset.
  final String Function(String name) rename;
  final String Function(String name) delete;

  /// The delete confirmation's title.
  final String Function(String name) deleteConfirm;
  final String cancel;
  final String save;

  /// The confirmation's destructive button.
  final String deleteAction;

  /// The discard button's tooltip and the confirmation's confirm button: drop
  /// the edits made to a preset and re-apply it.
  final String discard;

  /// The discard confirmation's title ("Discard changes?").
  final String discardTitle;

  /// The discard confirmation's message.
  final String Function(String name) discardConfirm;
}

/// The commands a preset UI offers (save as new, rename, delete, discard),
/// with their name dialog and confirmations, shared by [PresetPicker] and any
/// other control that lists presets its own way (the Looks chips).
///
/// Widgets are named `<keyPrefix>Actions`, `SaveNew`, `Rename`, `Delete`,
/// `DeleteConfirm`, `Discard`, `DiscardConfirm` and `NameInput`, and the Save
/// button of an edited preset `Update`.
@immutable
class PresetActions {
  const new({
    required this.keyPrefix,
    required this.labels,
    required this.onSaveNew,
    required this.onRename,
    required this.onDelete,
    this.onDiscard,
  });

  final String keyPrefix;
  final PresetPickerLabels labels;
  final Future<String?> Function(String name) onSaveNew;
  final Future<String?> Function(String id, String name) onRename;
  final Future<void> Function(String id) onDelete;
  final Future<void> Function(String id)? onDiscard;

  ValueKey<String> key(String suffix) => ValueKey<String>('$keyPrefix$suffix');

  /// The name dialog: save the current values as new (named [initialName]
  /// to start with), or [rename] a preset.
  Future<void> nameDialog(
    BuildContext context, {
    PresetPickerEntry? rename,
    String initialName = '',
  }) {
    return showDialog<String>(
      context: context,
      builder: (context) => TextEntryDialog(
        title: rename == null ? labels.saveNew : labels.renameTitle,
        initialText: rename?.label ?? initialName,
        fieldKey: key('NameInput'),
        fieldLabel: labels.nameField,
        confirmLabel: labels.save,
        cancelLabel: labels.cancel,
        onSubmit: (raw) =>
            rename == null ? onSaveNew(raw) : onRename(rename.id, raw),
      ),
    );
  }

  Future<void> confirmDiscard(
    BuildContext context,
    PresetPickerEntry preset,
  ) async {
    final discard = await showConfirmDialog(
      context,
      title: labels.discardTitle,
      message: labels.discardConfirm(preset.label),
      confirmLabel: labels.discard,
      cancelLabel: labels.cancel,
      confirmKey: key('DiscardConfirm'),
    );
    if (discard && context.mounted) await onDiscard!(preset.id);
  }

  Future<void> confirmDelete(
    BuildContext context,
    PresetPickerEntry preset,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          labels.deleteConfirm(preset.label),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(labels.cancel),
          ),
          FilledButton(
            key: key('DeleteConfirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(labels.deleteAction),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) await onDelete(preset.id);
  }
}

/// Shrinks an icon button to 36 dp, for a 44 dp control.
final ButtonStyle _denseIconButton = IconButton.styleFrom(
  minimumSize: const Size.square(36),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// The buttons of a preset whose values were edited: ✕ Discard (confirmed;
/// only with a [discard] preset to go back to) and Save, which runs [onSave].
/// [dense] makes both 36 dp tall, for a 44 dp control. [iconSave] shows Save as
/// a check icon (tooltip: its label) where the text button would not fit.
List<Widget> presetEditedButtons(
  BuildContext context, {
  required PresetActions actions,
  required VoidCallback onSave,
  required Key saveKey,
  PresetPickerEntry? discard,
  bool dense = false,
  bool iconSave = false,
}) => presetSaveButtons(
  context,
  saveLabel: actions.labels.save,
  onSave: onSave,
  saveKey: saveKey,
  discardLabel: discard != null && actions.onDiscard != null
      ? actions.labels.discard
      : null,
  discardKey: actions.key('Discard'),
  onDiscard: () => unawaited(actions.confirmDiscard(context, discard!)),
  dense: dense,
  iconSave: iconSave,
);

/// The ✕ and Save buttons of [presetEditedButtons] for a caller with its own
/// discard flow: ✕ shows with a [discardLabel] (its tooltip) and runs
/// [onDiscard], or is disabled without one; a null [onSave] disables Save.
/// [saveTooltip] (say, with a shortcut) wraps the text Save button.
List<Widget> presetSaveButtons(
  BuildContext context, {
  required String saveLabel,
  required VoidCallback? onSave,
  required Key saveKey,
  String? discardLabel,
  Key? discardKey,
  VoidCallback? onDiscard,
  String? saveTooltip,
  bool dense = false,
  bool iconSave = false,
}) {
  final save = FilledButton.tonal(
    key: saveKey,
    style: FilledButton.styleFrom(
      minimumSize: dense ? const Size(0, 36) : null,
      tapTargetSize: dense ? MaterialTapTargetSize.shrinkWrap : null,
    ),
    onPressed: onSave,
    child: Text(saveLabel),
  );
  return <Widget>[
    if (discardLabel != null)
      IconButton(
        key: discardKey,
        tooltip: discardLabel,
        style: dense ? _denseIconButton : null,
        onPressed: onDiscard,
        icon: const Icon(Icons.close),
      ),
    if (iconSave)
      IconButton.filledTonal(
        key: saveKey,
        tooltip: saveTooltip ?? saveLabel,
        style: dense ? _denseIconButton : null,
        onPressed: onSave,
        icon: const Icon(Icons.check),
      )
    else if (saveTooltip != null)
      Tooltip(message: saveTooltip, child: save)
    else
      save,
  ];
}

/// Width of [text] in [style] at the current text size.
double presetTextWidth(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Width of the text Save button of [presetEditedButtons] at the current text
/// size, for deciding whether it fits or becomes an icon.
double presetSaveButtonWidth(BuildContext context, String label) =>
    // The button's own 24 dp padding on both sides, and its 64 dp minimum.
    math.max(
      64,
      presetTextWidth(context, label, Theme.of(context).textTheme.labelLarge) +
          48,
    );

/// The narrowest the preset menu keeps beside the edited buttons before Save
/// becomes an icon.
const double _kPresetMenuMinWidth = 144;

/// The ⋮ menu of [PresetActions]: "Save as New…" (named [saveNewName] to start
/// with), then Rename and Delete for [manage] and Delete for [extraDelete]. A
/// null [manage] hides Rename and Delete, so a built-in preset can be saved
/// as new but never renamed. With nothing to offer the button is disabled.
class PresetActionsMenu extends StatelessWidget {
  const new({
    required this.actions,
    this.enabled = true,
    this.showSaveNew = true,
    this.saveNewName = '',
    this.dense = false,
    this.buttonKey,
    this.manage,
    this.extraDelete = const <PresetPickerEntry>[],
    super.key,
  });

  final PresetActions actions;
  final bool enabled;

  /// Whether the menu lists "Save current as new" (the Looks row has its own
  /// button for it).
  final bool showSaveNew;

  /// The name "Save as New…" offers to start with.
  final String saveNewName;

  /// The ⋮ button's key; `<prefix>Actions` without one.
  final Key? buttonKey;

  /// A 36 dp button, for a control that is 44 dp tall (the Looks pill).
  final bool dense;

  /// The preset Rename and Delete act on.
  final PresetPickerEntry? manage;

  /// More presets that can only be deleted.
  final List<PresetPickerEntry> extraDelete;

  @override
  Widget build(BuildContext context) {
    final labels = actions.labels;
    final hasItems = showSaveNew || manage != null || extraDelete.isNotEmpty;
    Widget menuLabel(String text) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return MenuAnchor(
      builder: (context, menu, _) => IconButton(
        key: buttonKey ?? actions.key('Actions'),
        tooltip: labels.actions,
        style: dense ? _denseIconButton : null,
        onPressed: enabled && hasItems
            ? () => menu.isOpen ? menu.close() : menu.open()
            : null,
        icon: const Icon(Icons.more_vert),
      ),
      menuChildren: [
        if (showSaveNew)
          MenuItemButton(
            key: actions.key('SaveNew'),
            leadingIcon: const Icon(Icons.add),
            onPressed: () => unawaited(
              actions.nameDialog(context, initialName: saveNewName),
            ),
            child: Text('${labels.saveNew}…'),
          ),
        for (final entry in extraDelete)
          MenuItemButton(
            leadingIcon: const Icon(Icons.delete_outline),
            onPressed: () => unawaited(actions.confirmDelete(context, entry)),
            child: menuLabel(labels.delete(entry.label)),
          ),
        if (manage case final manage?) ...[
          MenuItemButton(
            key: actions.key('Rename'),
            leadingIcon: const Icon(Icons.edit_outlined),
            onPressed: () =>
                unawaited(actions.nameDialog(context, rename: manage)),
            child: menuLabel(labels.rename(manage.label)),
          ),
          MenuItemButton(
            key: actions.key('Delete'),
            leadingIcon: const Icon(Icons.delete_outline),
            onPressed: () => unawaited(actions.confirmDelete(context, manage)),
            child: menuLabel(labels.delete(manage.label)),
          ),
        ],
      ],
    );
  }
}

/// A full-width preset menu pill with a ⋮ menu to save, update, rename and delete
/// presets, independent of what a preset holds.
///
/// The menu lists [entries] (a "Custom" entry first while [selectedId] is
/// null). The menu acts on [updateId] (Update) and [manageId] (Rename and
/// Delete); a null id hides its item. While [selectedId] is null and
/// [updateId] names the preset being edited, the entry reads `<name>*`, like
/// the equalizer's unsaved changes, and the row shows ✕ (a confirmed discard
/// that re-applies that preset, with [onDiscard]) and Save ([onUpdate]) before
/// the ⋮. Name validation belongs to the callers:
/// [onSaveNew] and [onRename] return an error shown inline in the name dialog,
/// or null once saved.
///
/// [keyPrefix] names the widgets (`<prefix>Dropdown`, `Actions`, `SaveNew`,
/// `Update`, `Rename`, `Delete`, `DeleteConfirm`, `Discard`, `DiscardConfirm`,
/// `NameInput`).
class PresetPicker extends StatefulWidget {
  const new({
    required this.entries,
    required this.selectedId,
    required this.labels,
    required this.icon,
    required this.onSelect,
    required this.onSaveNew,
    required this.onRename,
    required this.onDelete,
    this.customIcon = Icons.tune,
    this.mirrorCustomIcon = false,
    this.onUpdate,
    this.onDiscard,
    this.updateId,
    this.manageId,
    this.enabled = true,
    this.keyPrefix = 'preset',
    super.key,
  });

  final List<PresetPickerEntry> entries;

  /// The chosen entry; null means the values match none ("Custom").
  final String? selectedId;
  final PresetPickerLabels labels;
  final IconData icon;

  /// The "Custom" entry's icon, flipped with [mirrorCustomIcon].
  final IconData customIcon;
  final bool mirrorCustomIcon;
  final bool enabled;
  final String keyPrefix;

  /// The preset Update overwrites, typically the one being edited.
  final String? updateId;

  /// The preset Rename and Delete act on: the selected one, else the one being
  /// edited.
  final String? manageId;

  final Future<void> Function(String id) onSelect;
  final Future<String?> Function(String name) onSaveNew;
  final Future<void> Function(String id)? onUpdate;

  /// Re-applies the preset the values were edited from.
  final Future<void> Function(String id)? onDiscard;
  final Future<String?> Function(String id, String name) onRename;
  final Future<void> Function(String id) onDelete;

  @override
  State<PresetPicker> createState() => _PresetPickerState();
}

class _PresetPickerState extends State<PresetPicker> {
  static const _customId = 'custom';

  PresetPickerEntry? _entry(String? id) =>
      widget.entries.where((e) => e.id == id).firstOrNull;

  ValueKey<String> _key(String suffix) =>
      ValueKey<String>('${widget.keyPrefix}$suffix');

  PresetActions get _actions => PresetActions(
    keyPrefix: widget.keyPrefix,
    labels: widget.labels,
    onSaveNew: widget.onSaveNew,
    onRename: widget.onRename,
    onDelete: widget.onDelete,
    onDiscard: widget.onDiscard,
  );

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    final selected = widget.selectedId;
    final update = _entry(widget.updateId);
    final edited = selected == null ? update : null;
    final options = <NavisMenuOption<String>>[
      if (selected == null)
        NavisMenuOption(
          value: _customId,
          label: edited == null ? labels.custom : '${edited.label}*',
          icon: widget.customIcon,
          mirrorIcon: widget.mirrorCustomIcon,
        ),
      for (final entry in widget.entries)
        NavisMenuOption(
          value: entry.id,
          label: entry.label,
          icon: entry.icon ?? widget.icon,
          mirrorIcon: entry.mirrorIcon,
          enabled: entry.enabled,
          disabledReason: entry.disabledReason,
        ),
    ];
    final shown = selected ?? _customId;
    final manage = _entry(widget.manageId);
    return LayoutBuilder(
      builder: (context, constraints) {
        // ✕, ⋮ and the two 4 dp gaps take 104 dp beside Save.
        final iconSave =
            constraints.maxWidth -
                104 -
                presetSaveButtonWidth(context, labels.save) <
            _kPresetMenuMinWidth;
        return Row(
          children: [
            Expanded(
              child: NavisMenuPicker<String>(
                key: _key('Dropdown'),
                enabled: widget.enabled,
                expand: true,
                label: labels.picker,
                value: shown,
                options: options,
                onSelected: (id) {
                  if (id == _customId || id == selected) return;
                  unawaited(widget.onSelect(id));
                },
              ),
            ),
            if (edited != null && widget.onUpdate != null) ...[
              const SizedBox(width: 4),
              ...presetEditedButtons(
                context,
                actions: _actions,
                saveKey: _key('Update'),
                // An unavailable origin (say, unsupported here) cannot be
                // re-applied.
                discard: edited.enabled ? edited : null,
                iconSave: iconSave,
                onSave: () => unawaited(widget.onUpdate!(edited.id)),
              ),
            ],
            const SizedBox(width: 4),
            PresetActionsMenu(
              actions: _actions,
              enabled: widget.enabled,
              manage: manage,
              // Entries that are unavailable here stay deletable.
              extraDelete: [
                for (final entry in widget.entries)
                  if (!entry.enabled && entry.id != manage?.id) entry,
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A one-field dialog whose [onSubmit] validates and applies the text,
/// returning an error to show under the field or null to close with the text.
/// Used for preset names and, with [numeric], for exact number entry.
class TextEntryDialog extends StatefulWidget {
  const new({
    required this.title,
    required this.initialText,
    required this.onSubmit,
    required this.confirmLabel,
    required this.cancelLabel,
    this.fieldKey,
    this.fieldLabel,
    this.numeric = false,
    super.key,
  });

  final String title;
  final String initialText;
  final Future<String?> Function(String text) onSubmit;
  final String confirmLabel;
  final String cancelLabel;
  final Key? fieldKey;
  final String? fieldLabel;

  /// Shows the signed decimal keyboard.
  final bool numeric;

  @override
  State<TextEntryDialog> createState() => _TextEntryDialogState();
}

class _TextEntryDialogState extends State<TextEntryDialog> {
  late final TextEditingController _input;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.initialText);
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    final error = await widget.onSubmit(_input.text);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(_input.text);
    } else {
      setState(() {
        _error = error;
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: widget.fieldKey,
        controller: _input,
        autofocus: true,
        keyboardType: widget.numeric
            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
            : TextInputType.text,
        decoration: InputDecoration(
          errorText: _error,
          labelText: widget.fieldLabel,
        ),
        onSubmitted: _saving ? null : (_) => unawaited(_submit()),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
