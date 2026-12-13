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
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/file_utils.dart';

/// Asks for a preset name; null when the dialog is dismissed.
Future<String?> eqPromptName(BuildContext context, String initial) =>
    showDialog<String>(
      context: context,
      builder: (_) => EqNameDialog(initial: initial),
    );

/// Saves the current curve (or [preset], a duplicate) under a new name.
///
/// [host] is the long-lived owner (the Equalizer page): the commit applies
/// while it is mounted even if [context]'s sheet or dialog was closed under
/// the name prompt. Defaults to [context].
Future<void> eqSaveAs(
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
  if (name != null && (host ?? context).mounted) {
    await controller.saveAs(name, imported: preset, activate: preset == null);
  }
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

/// The per-preset overflow menu: duplicate, export, rename, delete.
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
      tooltip: l10n.eqPresets,
      onSelected: (action) => unawaited(_action(context, ref, action)),
      itemBuilder: (_) => [
        PopupMenuItem(value: 'duplicate', child: Text(l10n.eqDuplicate)),
        PopupMenuItem(value: 'export', child: Text(l10n.eqExport)),
        if (!preset.builtIn) ...[
          PopupMenuItem(value: 'rename', child: Text(l10n.eqRename)),
          PopupMenuItem(value: 'delete', child: Text(l10n.eqDelete)),
        ],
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
            final name = await eqPromptName(
              context,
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

/// The preset library: AutoEQ, import, save as, drafts, user and built-in
/// presets. [panel] is the docked side panel (stays open on selection);
/// otherwise it is a sheet that calls [close] after a selection.
class EqPresetLibrary extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.panel = false,
    required this.close,
    this.onDeleted,
    this.host,
    this.importing,
  });

  final bool panel;
  final VoidCallback close;

  /// The long-lived owner (the Equalizer page). Rename, duplicate, Save as and
  /// import commit while it is mounted, even if this sheet or dialog was
  /// closed under their prompt. Defaults to this widget's own context.
  final BuildContext? host;

  /// Whether an import is running, owned by [host] so a reopened library
  /// cannot start a second one. Defaults to a per-library flag.
  final ValueNotifier<bool>? importing;

  /// Called after a user preset was deleted, so the owner can offer Undo.
  final ValueChanged<EqPreset>? onDeleted;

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
    final panel = widget.panel;
    final close = widget.close;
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
        onTap: () {
          unawaited(controller.selectPreset(preset));
          if (!panel) close();
        },
        trailing: EqPresetMenu(
          preset: preset,
          onDeleted: widget.onDeleted,
          host: widget.host,
        ),
      );
    }

    final user = value.presets;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(l10n.eqPresets, style: theme.textTheme.titleLarge),
              ),
            ),
            if (panel)
              IconButton(
                tooltip: l10n.eqCloseLibrary,
                onPressed: close,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          style: NavisColorStyleData.tonalStyleOf(context),
          key: const ValueKey('eq-autoeq'),
          onPressed: _importing ? null : () => unawaited(_import('autoeq')),
          icon: const Icon(Icons.headphones_outlined),
          label: Text(l10n.eqAutoEq),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _importButton(),
            OutlinedButton.icon(
              onPressed: () =>
                  unawaited(eqSaveAs(context, ref, host: widget.host)),
              icon: const Icon(Icons.add),
              label: Text(l10n.eqSaveAs),
            ),
          ],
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
            onTap: () {
              unawaited(controller.selectCustom());
              if (!panel) close();
            },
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

  Widget _importButton() => PopupMenuButton<String>(
    enabled: !_importing,
    tooltip: l10n.eqImport,
    onSelected: (action) => unawaited(_import(action)),
    itemBuilder: (_) => [
      PopupMenuItem(value: 'file', child: Text(l10n.eqImportFile)),
      PopupMenuItem(value: 'paste', child: Text(l10n.eqImportPaste)),
    ],
    child: IgnorePointer(
      child: OutlinedButton.icon(
        onPressed: _importing ? null : () {},
        icon: const Icon(Icons.file_download_outlined),
        label: Text(l10n.eqImport),
      ),
    ),
  );

  Future<void> _import(String action) async {
    // Everything after an await goes through these and the host: this state
    // may be gone by then (sheet or dialog closed under a prompt).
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
          context: context,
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
          context: context,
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
          context: context,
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
