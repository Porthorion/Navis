import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/equalizer/data/eq_import_parser.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_import_dialogs.dart';
import 'package:navis/src/features/equalizer/presentation/eq_import_messages.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/file_utils.dart';

/// Asks for a preset name; null when the dialog is dismissed.
Future<String?> eqPromptName(BuildContext context, String initial) =>
    showDialog<String>(
      context: context,
      builder: (_) => EqNameDialog(initial: initial),
    );

/// Saves the current curve (or [preset], a duplicate) under a new name; the
/// saved preset, or null when cancelled or refused.
///
/// [host] is the long-lived owner (the Equalizer page): the commit applies
/// while it is mounted even if [context] was rebuilt elsewhere or its dialog closed under
/// the name prompt. Defaults to [context].
Future<EqPreset?> eqSaveAs(
  BuildContext context,
  WidgetRef ref, {
  EqPreset? preset,
  BuildContext? host,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final controller = ref.read(equalizerProvider.notifier);
  final name = await eqPromptName(
    context,
    controller.suggestedName(
      preset?.name ??
          ref.read(equalizerProvider).requireValue.selected?.name ??
          l10n.eqCustom,
    ),
  );
  if (name == null || !(host ?? context).mounted) return null;
  return await controller.saveAs(
    name,
    imported: preset,
    activate: preset == null,
  );
}

/// Shows on [context]'s own notices while it is mounted (so a dialog's own
/// host shows it), else on the long-lived [host]'s.
void _error(BuildContext context, BuildContext host, String message) =>
    showAppNotice(
      context.mounted ? context : host,
      message: message,
      level: AppNoticeLevel.error,
    );

/// Fixed layouts already state their band count; parametric ones need it.
String eqPresetSummary(AppLocalizations l10n, EqConfiguration configuration) =>
    configuration.mode == EqMode.simple || configuration.mode == EqMode.tenBand
    ? eqModeLabel(l10n, configuration.mode)
    : '${eqModeLabel(l10n, configuration.mode)} · ${l10n.eqFilterCount(configuration.filters.length)}';

/// The per-preset overflow menu: rename, duplicate, export, delete (rename and
/// delete for your own presets only).
class EqPresetMenu extends ConsumerWidget {
  const new({super.key, required this.preset, this.onDeleted, this.host});

  final EqPreset preset;

  /// See [eqSaveAs]; defaults to the menu's own context.
  final BuildContext? host;

  /// Called after [preset] was deleted, so the owner can offer Undo.
  final ValueChanged<EqPreset>? onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<String>(
      tooltip: l10n.eqPresetActions(preset.name),
      onSelected: (action) => unawaited(_action(context, ref, action)),
      itemBuilder: (_) => [
        if (!preset.builtIn)
          PopupMenuItem(value: 'rename', child: Text(l10n.eqRename)),
        PopupMenuItem(value: 'duplicate', child: Text(l10n.eqDuplicate)),
        PopupMenuItem(value: 'export', child: Text(l10n.eqExport)),
        if (!preset.builtIn)
          PopupMenuItem(value: 'delete', child: Text(l10n.eqDelete)),
      ],
    );
  }

  Future<void> _action(
    BuildContext context,
    WidgetRef ref,
    String action,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(equalizerProvider.notifier);
    final host = this.host ?? context;
    switch (action) {
      case 'rename':
        final name = await eqPromptName(context, preset.name);
        if (name != null && host.mounted) {
          await controller.rename(preset, name);
        }
      case 'duplicate':
        await eqSaveAs(context, ref, preset: preset, host: host);
      case 'delete':
        var discardDrafts = false;
        if (ref.read(equalizerProvider).requireValue.hasDraft(preset.id)) {
          final action = await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(l10n.eqDelete),
              content: Text(l10n.eqDeleteDraftDescription),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.eqCancel),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, 'save'),
                  child: Text(l10n.eqSaveAs),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, 'discard'),
                  child: Text(l10n.eqDiscardDelete),
                ),
              ],
            ),
          );
          if (action == null || !host.mounted) return;
          if (action == 'save') {
            // The row may be gone by now (the view re-laid out): ask on the
            // long-lived host.
            final name = await eqPromptName(
              host,
              controller.suggestedName(preset.name),
            );
            if (name == null ||
                await controller.preserveDraftAs(preset, name) == null) {
              return;
            }
          }
          discardDrafts = true;
        }
        if (await controller.deletePreset(
          preset,
          discardDrafts: discardDrafts,
        )) {
          onDeleted?.call(preset);
        }
      case 'export':
        try {
          final safe = safeFileNameComponent(
            preset.name,
            fallback: l10n.eqImportDefaultName,
          );
          await FilePicker.saveFile(
            fileName: '$safe.navis-eq.json',
            bytes: Uint8List.fromList(
              utf8.encode(
                const JsonEncoder.withIndent('  ').convert(preset.toJson()),
              ),
            ),
            mimeType: 'application/json',
          );
        } on Object {
          if (host.mounted) _error(context, host, l10n.eqExportError);
        }
    }
  }
}

/// The preset library, shown in Choose a Preset: AutoEQ, import, save as,
/// drafts, user and built-in presets. Selecting a preset applies it and calls
/// [onSelected] (the sheet closes).
class EqPresetLibrary extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.onDeleted,
    this.host,
    this.importing,
    this.onSelected,
  });

  /// The long-lived owner (the Equalizer page). Rename, duplicate, Save as and
  /// import commit, and their dialogs open, while it is mounted even if this
  /// library was rebuilt elsewhere (the page re-laid out) under their prompt.
  /// Defaults to this widget's own context.
  final BuildContext? host;

  /// Whether an import is running, owned by [host] so a reopened library
  /// cannot start a second one. Defaults to a per-library flag.
  final ValueNotifier<bool>? importing;

  /// Called after a user preset was deleted, so the owner can offer Undo.
  final ValueChanged<EqPreset>? onDeleted;

  /// Called after a preset (or the Custom draft) was chosen, so the owner can
  /// close the sheet it shows this in.
  final VoidCallback? onSelected;

  @override
  ConsumerState<EqPresetLibrary> createState() => _EqPresetLibraryState();
}

class _EqPresetLibraryState extends ConsumerState<EqPresetLibrary> {
  late final ValueNotifier<bool> _importingOwn = ValueNotifier(false);
  ValueNotifier<bool> get _importingFlag => widget.importing ?? _importingOwn;
  bool get _importing => _importingFlag.value;

  late final ValueNotifier<bool> _flag = _importingFlag;
  BuildContext get _host => widget.host ?? context;

  @override
  void initState() {
    super.initState();
    _flag.addListener(_rebuild);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _flag.removeListener(_rebuild);
    _importingOwn.dispose();
    super.dispose();
  }

  EqController get controller => ref.read(equalizerProvider.notifier);
  AppLocalizations get l10n => AppLocalizations.of(context)!;

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(equalizerProvider).asData?.value;
    if (value == null) return const Center(child: CircularProgressIndicator());
    final theme = Theme.of(context);
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    Widget tile(EqPreset preset) {
      final selected = value.selectedPresetId == preset.id;
      final draft = value.hasDraft(preset.id);
      return ListTile(
        key: ValueKey('eq-preset-${preset.id}'),
        selected: selected,
        shape: NavisShapeData.of(context).mdShape,
        selectedTileColor: theme.colorScheme.surfaceContainerHighest,
        leading: Icon(
          selected
              ? Icons.check
              : preset.builtIn
              ? Icons.graphic_eq
              : preset.source != null
              ? Icons.headphones_outlined
              : Icons.tune,
        ),
        title: Text(
          '${preset.name}${draft ? '*' : ''}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          preset.builtIn
              ? l10n.eqBuiltIn
              : _presetSummary(preset.configuration),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => unawaited(_choose(controller.selectPreset(preset))),
        trailing: EqPresetMenu(
          preset: preset,
          onDeleted: widget.onDeleted,
          host: widget.host,
        ),
      );
    }

    final user = value.presets;
    // AutoEQ, Import and Save as New share a row of tiles; large text or a
    // narrow sheet stacks them as full-width rows.
    final tiles = <Widget Function({required bool row})>[
      ({required row}) => _ActionTile(
        key: const ValueKey('eq-autoeq'),
        icon: Icons.headphones_outlined,
        label: l10n.eqFindInAutoEq,
        row: row,
        onTap: _importing ? null : () => unawaited(_import('autoeq')),
      ),
      ({required row}) => _importTile(row: row),
      ({required row}) => _ActionTile(
        icon: Icons.add,
        label: l10n.eqSaveAs,
        row: row,
        onTap: () => unawaited(eqSaveAs(context, ref, host: widget.host)),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final stack =
                MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
                constraints.maxWidth < 340;
            return stack
                ? Column(
                    children: [
                      for (final (i, tile) in tiles.indexed) ...[
                        if (i > 0) const SizedBox(height: 8),
                        tile(row: true),
                      ],
                    ],
                  )
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, tile) in tiles.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(child: tile(row: false)),
                        ],
                      ],
                    ),
                  );
          },
        ),
        if (value.hasDraft(eqCustomWorkspace)) ...[
          section(l10n.eqUnsavedWork),
          ListTile(
            key: const ValueKey('eq-preset-custom'),
            shape: NavisShapeData.of(context).mdShape,
            selectedTileColor: theme.colorScheme.surfaceContainerHighest,
            leading: Icon(
              value.selectedPresetId == null ? Icons.check : Icons.edit_note,
            ),
            title: Text('${l10n.eqCustom}*'),
            selected: value.selectedPresetId == null,
            onTap: () => unawaited(_choose(controller.selectCustom())),
          ),
        ],
        if (user.isNotEmpty) ...[
          section(l10n.eqYourPresets),
          for (final preset in user) tile(preset),
        ],
        section(l10n.eqBuiltInPresets),
        for (final preset in EqPreset.builtIns) tile(preset),
      ],
    );
  }

  String _presetSummary(EqConfiguration configuration) =>
      eqPresetSummary(l10n, configuration);

  /// Applies the choice, then lets the owner close the sheet once it took.
  Future<void> _choose(Future<bool> choice) async {
    await choice;
    if (mounted) widget.onSelected?.call();
  }

  Widget _importTile({required bool row}) => PopupMenuButton<String>(
    enabled: !_importing,
    tooltip: l10n.eqImport,
    onSelected: (action) => unawaited(_import(action)),
    itemBuilder: (_) => [
      PopupMenuItem(value: 'file', child: Text(l10n.eqImportFile)),
      PopupMenuItem(value: 'paste', child: Text(l10n.eqImportPaste)),
    ],
    child: IgnorePointer(
      child: _ActionTile(
        icon: Icons.file_download_outlined,
        label: l10n.eqImport,
        row: row,
        onTap: _importing ? null : () {},
      ),
    ),
  );

  Future<void> _import(String action) async {
    // Everything after an await goes through these and the host: this state
    // may be gone by then (the page re-laid out under a prompt).
    final l10n = this.l10n;
    final controller = this.controller;
    final host = _host;
    final context = this.context;
    final flag = _flag;
    flag.value = true;
    try {
      EqImportResult? imported;
      if (action == 'autoeq') {
        final preset = await showDialog<EqPreset>(
          context: host,
          builder: (_) => const EqAutoEqDialog(),
        );
        if (preset != null) {
          imported = EqImportResult(
            preset: preset,
            format: EqImportFormat.parametric,
          );
        }
      } else if (action == 'paste') {
        imported = await showDialog<EqImportResult>(
          context: host,
          builder: (_) => const EqPasteDialog(),
        );
      } else {
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['txt', 'json'],
        );
        if (file != null) {
          // Some platforms cannot report the size before reading, so the
          // bytes read are checked as well.
          final size = await file.length();
          if (size != null && size > EqImportParser.maximumBytes) {
            throw EqImportException(EqImportErrorCode.tooLarge);
          }
          final bytes = await file.readAsBytes();
          if (bytes.length > EqImportParser.maximumBytes) {
            throw EqImportException(EqImportErrorCode.tooLarge);
          }
          // The contents decide the format and encoding; the file name is
          // only the suggested preset name.
          imported = EqImportParser().parseBytes(
            bytes,
            id: 'preview',
            name: file.name.replaceAll(
              RegExp(r'\.(txt|json)$', caseSensitive: false),
              '',
            ),
          );
        }
      }
      if (imported != null && host.mounted) {
        final preset = imported.preset;
        final choice = await showDialog<(String, bool)>(
          context: host,
          builder: (_) => EqImportPreviewDialog(
            preset: preset,
            name: controller.suggestedName(preset.name),
            warnings: imported!.warnings,
          ),
        );
        if (choice != null && host.mounted) {
          await controller.saveAs(
            choice.$1,
            imported: preset,
            activate: choice.$2,
            enable: choice.$2,
          );
        }
      }
    } on EqImportException catch (error) {
      if (host.mounted)
        _error(context, host, describeEqImportError(l10n, error));
    } on Object catch (error, stackTrace) {
      AppLogger.warning('EQ import failed. $error\n$stackTrace');
      if (host.mounted) _error(context, host, l10n.eqImportError);
    } finally {
      if (host.mounted) flag.value = false;
    }
  }
}

/// One of the three action tiles above the list: icon over label, at least
/// 64 dp tall; [row] is the full-width row form.
class _ActionTile extends StatelessWidget {
  const new({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.row = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = row
        ? Row(
            children: [
              Icon(icon),
              const SizedBox(width: 12),
              Expanded(child: Text(label)),
            ],
          )
        : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium,
              ),
            ],
          );
    return Semantics(
      button: true,
      enabled: onTap != null,
      excludeSemantics: true,
      label: label,
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? .5 : 1,
        child: Material(
          color: colors.secondaryContainer,
          shape: NavisShapeData.of(context).mdShape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
