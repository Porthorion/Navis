import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';

/// One choice in a [PresetPicker].
@immutable
class PresetPickerEntry {
  const new({
    required this.id,
    required this.label,
    this.icon,
    this.enabled = true,
    this.disabledReason,
  });

  final String id;
  final String label;

  /// Leading icon; the picker's own `icon` when null.
  final IconData? icon;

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
    required this.update,
    required this.rename,
    required this.delete,
    required this.deleteConfirm,
    required this.nameField,
    required this.renameTitle,
    required this.cancel,
    required this.save,
    required this.deleteAction,
    required this.discard,
    required this.discardShort,
    required this.discardConfirm,
  });

  /// The dropdown's floating label.
  final String picker;

  /// The entry shown while the values match no preset.
  final String custom;

  /// Tooltip of the ⋮ button.
  final String actions;
  final String saveNew;
  final String renameTitle;
  final String nameField;

  /// Menu items that act on a named preset.
  final String Function(String name) update;
  final String Function(String name) rename;
  final String Function(String name) delete;

  /// The delete confirmation's title.
  final String Function(String name) deleteConfirm;
  final String cancel;
  final String save;

  /// The confirmation's destructive button.
  final String deleteAction;

  /// The icon button's tooltip, the confirmation's title and its confirm
  /// button: drop the edits made to a preset and re-apply it.
  final String discard;

  /// The same action as the visible button's text when there is room.
  final String discardShort;

  /// The discard confirmation's message.
  final String Function(String name) discardConfirm;
}

/// The commands a preset UI offers (save, update, rename, delete, discard),
/// with their name dialog and confirmations, shared by [PresetPicker] and any
/// other control that lists presets its own way (the Looks chips).
///
/// Widgets are named `<keyPrefix>Actions`, `SaveNew`, `Update`, `Rename`,
/// `Delete`, `DeleteConfirm`, `Discard`, `DiscardConfirm` and `NameInput`.
@immutable
class PresetActions {
  const new({
    required this.keyPrefix,
    required this.labels,
    required this.onSaveNew,
    required this.onRename,
    required this.onDelete,
    this.onUpdate,
    this.onDiscard,
  });

  final String keyPrefix;
  final PresetPickerLabels labels;
  final Future<String?> Function(String name) onSaveNew;
  final Future<String?> Function(String id, String name) onRename;
  final Future<void> Function(String id) onDelete;
  final Future<void> Function(String id)? onUpdate;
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
      title: labels.discard,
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

/// The ⋮ menu of [PresetActions]. Each command shows only for the preset it
/// is given: a null [update], [manage] or [discard] hides its items, so a
/// built-in preset can offer Discard but never Update, Rename or Delete. With
/// nothing to offer the button is disabled.
class PresetActionsMenu extends StatelessWidget {
  const new({
    required this.actions,
    this.enabled = true,
    this.showSaveNew = true,
    this.update,
    this.manage,
    this.discard,
    this.extraDelete = const <PresetPickerEntry>[],
    super.key,
  });

  final PresetActions actions;
  final bool enabled;

  /// Whether the menu lists "Save current as new" (the Looks row has its own
  /// button for it).
  final bool showSaveNew;

  /// The preset Update overwrites.
  final PresetPickerEntry? update;

  /// The preset Rename and Delete act on.
  final PresetPickerEntry? manage;

  /// The preset Discard re-applies, in the menu.
  final PresetPickerEntry? discard;

  /// More presets that can only be deleted.
  final List<PresetPickerEntry> extraDelete;

  @override
  Widget build(BuildContext context) {
    final labels = actions.labels;
    final canUpdate = update != null && actions.onUpdate != null;
    final canDiscard = discard != null && actions.onDiscard != null;
    final hasItems =
        showSaveNew ||
        canUpdate ||
        canDiscard ||
        manage != null ||
        extraDelete.isNotEmpty;
    Widget menuLabel(String text) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return MenuAnchor(
      builder: (context, menu, _) => IconButton(
        key: actions.key('Actions'),
        tooltip: labels.actions,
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
            onPressed: () => unawaited(actions.nameDialog(context)),
            child: Text(labels.saveNew),
          ),
        if (canUpdate)
          MenuItemButton(
            key: actions.key('Update'),
            leadingIcon: const Icon(Icons.save_outlined),
            onPressed: () => unawaited(actions.onUpdate!(update!.id)),
            child: menuLabel(labels.update(update!.label)),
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
        if (canDiscard)
          MenuItemButton(
            key: actions.key('Discard'),
            leadingIcon: const Icon(Icons.restore),
            onPressed: () =>
                unawaited(actions.confirmDiscard(context, discard!)),
            child: menuLabel(labels.discard),
          ),
      ],
    );
  }
}

/// A compact preset dropdown with a ⋮ menu to save, update, rename and delete
/// presets, independent of what a preset holds.
///
/// The dropdown lists [entries] (a "Custom" entry first while [selectedId] is
/// null). The menu acts on [updateId] (Update) and [manageId] (Rename and
/// Delete); a null id hides its item. While [selectedId] is null and
/// [updateId] names the preset being edited, the entry reads `<name>*`, like
/// the equalizer's unsaved changes, and [onDiscard] (when given) adds a
/// confirmed Discard item that re-applies that preset. Name validation belongs to the callers:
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
    onUpdate: widget.onUpdate,
    onDiscard: widget.onDiscard,
  );

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    final selected = widget.selectedId;
    final update = _entry(widget.updateId);
    final edited = selected == null ? update : null;
    // An unavailable origin (say, unsupported here) cannot be re-applied.
    final canDiscard =
        edited != null && edited.enabled && widget.onDiscard != null;
    final entries = <DropdownMenuEntry<String>>[
      if (selected == null)
        DropdownMenuEntry(
          value: _customId,
          label: edited == null ? labels.custom : '${edited.label}*',
          leadingIcon: const Icon(Icons.tune, size: 20),
        ),
      for (final entry in widget.entries)
        DropdownMenuEntry(
          value: entry.id,
          label: entry.label,
          leadingIcon: Icon(entry.icon ?? widget.icon, size: 20),
          enabled: entry.enabled,
          trailingIcon: entry.enabled
              ? null
              : Tooltip(
                  message: entry.disabledReason ?? '',
                  child: const Icon(Icons.block, size: 18),
                ),
        ),
    ];
    final shown = selected ?? _customId;
    final shownEntry = entries.where((e) => e.value == shown).firstOrNull;
    final manage = _entry(widget.manageId);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
        final labelled = constraints.maxWidth >= 420 * scale;
        return Row(
          children: [
            Expanded(
              // Keyed by the shown selection so external changes (presets,
              // edits, the pinned reset) refresh the field text.
              child: KeyedSubtree(
                key: ValueKey<String>(
                  '${widget.keyPrefix}-$shown-${shownEntry?.label}',
                ),
                // A long name wraps (up to three lines) instead of being cut off;
                // the field only grows when the name needs it.
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final lines = _lines(
                      context,
                      shownEntry?.label ?? '',
                      constraints.maxWidth,
                    );
                    return DropdownMenu<String>(
                      key: _key('Dropdown'),
                      enabled: widget.enabled,
                      expandedInsets: EdgeInsets.zero,
                      requestFocusOnTap: false,
                      maxLines: lines,
                      menuHeight: 320,
                      label: Text(labels.picker),
                      leadingIcon: shownEntry?.leadingIcon,
                      initialSelection: shown,
                      dropdownMenuEntries: entries,
                      onSelected: (id) {
                        if (id == null || id == _customId || id == selected) {
                          return;
                        }
                        unawaited(widget.onSelect(id));
                      },
                    );
                  },
                ),
              ),
            ),
            if (canDiscard)
              // Like the equalizer: text when there is room, else an icon.
              if (labelled)
                TextButton(
                  key: _key('Discard'),
                  onPressed: () =>
                      unawaited(_actions.confirmDiscard(context, edited)),
                  child: Text(
                    labels.discardShort,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                IconButton(
                  key: _key('Discard'),
                  tooltip: labels.discard,
                  onPressed: () =>
                      unawaited(_actions.confirmDiscard(context, edited)),
                  icon: const Icon(Icons.restore),
                ),
            const SizedBox(width: 4),
            PresetActionsMenu(
              actions: _actions,
              enabled: widget.enabled,
              update: update,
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

  /// Lines (1 to 3) [text] needs in the field, measured against the width
  /// left after the field's chrome.
  ///
  /// The chrome is material_ui's default DropdownMenu field: a 48 dp leading
  /// icon box, a 48 dp trailing arrow button with 4 dp either side, and 16 dp
  /// of text padding (48 + 56 + 16 = 120). It is not exposed by the widget, so
  /// this mirrors it, so revisit it if the theme changes the field's padding or icons.
  int _lines(BuildContext context, String text, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: Theme.of(context).textTheme.bodyLarge),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 3,
    )..layout(maxWidth: (width - 120).clamp(1, double.infinity));
    final lines = painter.computeLineMetrics().length;
    painter.dispose();
    return lines.clamp(1, 3);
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
