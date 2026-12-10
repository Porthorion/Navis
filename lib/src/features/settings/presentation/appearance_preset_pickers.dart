import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common/preset_names.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/preset_picker.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_controller.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_style_schemes.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Why a preset or Look could not be saved, in the words of the name dialog
/// and of the notice shown for the other commands.
String presetFailureMessage(
  AppLocalizations l10n,
  PresetFailure failure, {
  bool look = false,
}) => switch (failure) {
  PresetFailure.emptyName => l10n.appearancePresetNameEmpty,
  PresetFailure.duplicateName => l10n.appearancePresetNameTaken,
  PresetFailure.reservedName => l10n.appearancePresetNameReserved,
  PresetFailure.notFound =>
    look ? l10n.appearanceLooksMissing : l10n.appearancePresetMissing,
  PresetFailure.persistence => l10n.appearancePresetSaveFailure,
};

/// Shared wording for saved Looks.
PresetPickerLabels _labels(
  AppLocalizations l10n, {
  required String custom,
  required String picker,
  required String actions,
  required String saveNew,
  required String nameField,
}) => PresetPickerLabels(
  picker: picker,
  custom: custom,
  actions: actions,
  saveNew: saveNew,
  update: l10n.appearancePresetUpdateNamed,
  rename: l10n.appearancePresetRenameNamed,
  delete: l10n.appearancePresetDeleteNamed,
  deleteConfirm: l10n.appearancePresetDeleteConfirm,
  renameTitle: l10n.commonRename,
  nameField: nameField,
  cancel: l10n.commonCancel,
  save: l10n.commonSave,
  deleteAction: l10n.commonDelete,
  discard: l10n.eqDiscardChanges,
  discardShort: l10n.eqDiscard,
  discardConfirm: l10n.presetDiscardConfirm,
);

/// A starter's name in the app's language; a saved Look keeps its own.
String _lookName(AppLocalizations l10n, AppearanceLook look) =>
    switch (look.id) {
      'starter.navis' => l10n.appearanceStarterLookNavis,
      'starter.paper' => l10n.appearanceStarterLookPaper,
      'starter.cinema' => l10n.appearanceStarterLookCinema,
      'starter.evening' => l10n.appearanceStarterLookEvening,
      _ => look.name,
    };

/// The page and accent colours [look] gives, drawn from the colour scheme its
/// theme mode, style, accent and tuning build; fields it leaves out come from
/// the current [settings].
(Color surface, Color accent) _lookColors(
  AppearanceSnapshot look,
  AppSettingsModel settings,
  Brightness platform,
) {
  final mode = look.themeMode ?? settings.themeMode;
  final system = mode == 'system';
  final dark =
      mode == 'dark' || mode == 'oled' || system && platform == Brightness.dark;
  final oled =
      mode == 'oled' ||
      system && dark && (look.oledForAuto ?? settings.oledForAuto);
  final scheme = buildStyledColorScheme(
    seed: resolveColorSchemeSeedColor(
      look.colorSchemeSeed ??
          (look.clearColorSchemeSeed ? null : settings.colorSchemeSeed),
    ),
    brightness: dark ? Brightness.dark : Brightness.light,
    oled: oled,
    style: NavisColorStyle.parse(look.colorStyle ?? settings.colorStyle),
    adjustment: ColorTuning(
      vividness: look.colorVividness ?? settings.colorVividness,
      lightDepth: look.surfaceDepthLight ?? settings.surfaceDepthLight,
      darkDepth: look.surfaceDepthDark ?? settings.surfaceDepthDark,
      lightTint: look.surfaceTintLight ?? settings.surfaceTintLight,
      darkTint: look.surfaceTintDark ?? settings.surfaceTintDark,
      controls: NavisControlColor.parse(
        look.controlColor ?? settings.controlColor,
      ),
    ).forMode(dark: dark),
  );
  return (scheme.surface, scheme.primary);
}

/// A 20 dp dot split between a Look's page colour and its accent.
class _LookDot extends StatelessWidget {
  const new({required this.surface, required this.accent});

  final Color surface;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Theme.of(context).colorScheme.outline),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[surface, surface, accent, accent],
            stops: const <double>[0, 0.5, 0.5, 1],
          ),
        ),
        child: const SizedBox.square(dimension: 20),
      ),
    );
  }
}

/// Looks at the top of the Colors page: four starter Looks, then the user's
/// saved Looks, as a wrapping row of chips.
///
/// Choosing a chip applies that Look's whole appearance through
/// [AppearanceLooksController] and offers Undo. "Save Current as New Look"
/// follows the chips and the ⋮ menu holds Update, Rename, Delete and Discard.
/// A changed appearance reads "`Look`*" on the Look it came from; Update saves
/// over that Look, which is the stored selection, so it survives leaving the
/// page and restarts; Discard re-applies it. Starters cannot be updated,
/// renamed or deleted, so their menu offers Discard only.
class AppearanceLooksOption extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<AppearanceLooksOption> createState() =>
      _AppearanceLooksOptionState();
}

class _AppearanceLooksOptionState extends ConsumerState<AppearanceLooksOption> {
  void _notice(PresetFailure? failure) {
    if (failure == null || !mounted) return;
    showAppNotice(
      context,
      message: presetFailureMessage(
        AppLocalizations.of(context)!,
        failure,
        look: true,
      ),
      level: AppNoticeLevel.error,
    );
  }

  Future<void> _apply(String id, String name) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(appearanceLooksControllerProvider.notifier);
    final previous = await controller.apply(id);
    if (previous == null) return _notice(PresetFailure.persistence);
    if (!mounted) return;
    showAppNotice(
      context,
      message: l10n.appearanceLooksApplied(name),
      duration: const Duration(seconds: 6),
      actionLabel: l10n.commonUndo,
      onAction: () async => _notice(await controller.restore(previous)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(appearanceLooksControllerProvider);
    final controller = ref.read(appearanceLooksControllerProvider.notifier);
    final settings =
        ref.watch(appSettingsProvider).asData?.value ??
        const AppSettingsModel.defaults();
    final platform = MediaQuery.platformBrightnessOf(context);
    final selected = state.selectedLookId;
    final origin = state.originLookId;
    // Changed values keep the Look they came from on show, starred.
    final shown = selected ?? origin;
    final edited = selected == null ? origin : null;
    final looks = [...state.starters, ...state.looks];
    final names = {for (final look in looks) look.id: _lookName(l10n, look)};
    PresetPickerEntry? entry(String? id) => id == null || !names.containsKey(id)
        ? null
        : PresetPickerEntry(id: id, label: names[id]!);
    // Starters are built in: only saved Looks can be updated, renamed, deleted.
    PresetPickerEntry? saved(String? id) =>
        isStarterAppearanceLookId(id) ? null : entry(id);
    final actions = PresetActions(
      keyPrefix: 'appearanceLook',
      labels: _labels(
        l10n,
        custom: l10n.appearancePresetCustom,
        picker: l10n.appearanceLooksPicker,
        actions: l10n.appearanceLooksActions,
        saveNew: l10n.appearanceLooksSaveNew,
        nameField: l10n.appearanceLooksName,
      ),
      onSaveNew: (name) async {
        final failure = (await controller.saveAsNew(name)).failure;
        return failure == null
            ? null
            : presetFailureMessage(l10n, failure, look: true);
      },
      onUpdate: (id) async => _notice(await controller.update(id)),
      onDiscard: (id) async {
        if (await controller.apply(id) == null) {
          _notice(PresetFailure.persistence);
        }
      },
      onRename: (id, name) async {
        final failure = await controller.rename(id, name);
        return failure == null
            ? null
            : presetFailureMessage(l10n, failure, look: true);
      },
      onDelete: (id) async => _notice(await controller.delete(id)),
    );
    return HighlightedAppearanceOption(
      highlight: SetupHighlight.appearanceLooks,
      builder: (context, adornment) => AppearanceChoiceSection(
        title: l10n.appearanceLooksLabel,
        adornment: adornment,
        description: l10n.appearanceLooksSub,
        selector: Semantics(
          container: true,
          label: l10n.appearanceLooksPicker,
          child: Wrap(
            key: const ValueKey<String>('appearanceLookChips'),
            spacing: NavisSpace.xs,
            runSpacing: NavisSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final look in looks)
                _chip(context, look, names[look.id]!, settings, platform, (
                  selected: look.id == shown,
                  edited: look.id == edited,
                  // The current Look stays enabled (screen readers, focus);
                  // tapping it again does nothing.
                  onTap: look.id == selected
                      ? () {}
                      : () => unawaited(_apply(look.id, names[look.id]!)),
                )),
              TextButton.icon(
                key: const ValueKey<String>('appearanceLookSaveNew'),
                icon: const Icon(Icons.add),
                label: Text(l10n.appearanceLooksSaveNew),
                onPressed: () => unawaited(actions.nameDialog(context)),
              ),
              PresetActionsMenu(
                actions: actions,
                showSaveNew: false,
                // Update only while the values differ from the Look they came
                // from; Rename and Delete act on the shown Look.
                update: saved(edited),
                manage: saved(shown),
                discard: entry(edited),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    AppearanceLook look,
    String name,
    AppSettingsModel settings,
    Brightness platform,
    ({bool selected, bool edited, VoidCallback onTap}) state,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final (surface, accent) = _lookColors(look.snapshot, settings, platform);
    final starter = isStarterAppearanceLookId(look.id);
    final label = state.edited ? '$name*' : name;
    return ChoiceChip(
      key: ValueKey<String>('appearanceLookChip-${look.id}'),
      selected: state.selected,
      showCheckmark: false,
      avatar: _LookDot(surface: surface, accent: accent),
      label: Semantics(
        label: starter ? l10n.appearanceStarterLookSemantics(label) : label,
        excludeSemantics: true,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      // Re-choosing the shown Look does nothing; an edited one re-applies.
      onSelected: (_) => state.onTap(),
    );
  }
}
