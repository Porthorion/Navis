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
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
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

void _lookNotice(BuildContext context, PresetFailure? failure) {
  if (failure == null || !context.mounted) return;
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

/// The Looks commands over [AppearanceLooksController], shared by the Looks
/// row and [AppearanceLookStatusBar].
PresetActions _looksActions(BuildContext context, WidgetRef ref) {
  final l10n = AppLocalizations.of(context)!;
  final controller = ref.read(appearanceLooksControllerProvider.notifier);
  Future<void> report(Future<PresetFailure?> command) async {
    final failure = await command;
    if (context.mounted) _lookNotice(context, failure);
  }

  return PresetActions(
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
    onUpdate: (id) => report(controller.update(id)),
    onDiscard: (id) async {
      if (await controller.apply(id) == null && context.mounted) {
        _lookNotice(context, PresetFailure.persistence);
      }
    },
    onRename: (id, name) async {
      final failure = await controller.rename(id, name);
      return failure == null
          ? null
          : presetFailureMessage(l10n, failure, look: true);
    },
    onDelete: (id) => report(controller.delete(id)),
  );
}

/// The Look the appearance was changed from, with what to do about it: "`Look`*
/// Modified" and Save to Look (saved Looks only; starters are built in), Save
/// as New Look and Revert.
///
/// It reads the Looks controller, so every Appearance page shows the same bar
/// while the values differ from the Look's baseline (see
/// [AppearanceLookBaseline]) and nothing while they match it, no Look is
/// active or the Look was deleted. [inset] adds the page gutter and a top gap
/// for use as a page's first child; the Looks row embeds it without.
class AppearanceLookStatusBar extends ConsumerWidget {
  const new({this.inset = false, super.key});

  final bool inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appearanceLooksControllerProvider);
    final id = state.selectedLookId == null ? state.originLookId : null;
    final look = [
      ...state.starters,
      ...state.looks,
    ].where((look) => look.id == id).firstOrNull;
    if (look == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final name = _lookName(l10n, look);
    final actions = _looksActions(context, ref);
    final controller = ref.read(appearanceLooksControllerProvider.notifier);
    final bar = Semantics(
      container: true,
      child: DecoratedBox(
        key: const ValueKey<String>('appearanceLookStatusBar'),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(NavisRadius.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(NavisSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      '$name*',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: NavisSpace.xs),
                  Text(
                    l10n.appearanceLooksModified,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: NavisSpace.xs),
              Wrap(
                spacing: NavisSpace.xs,
                runSpacing: NavisSpace.xxs,
                children: <Widget>[
                  // Starters are built in: only a saved Look can be updated.
                  if (!isStarterAppearanceLookId(look.id))
                    FilledButton.tonal(
                      key: actions.key('Update'),
                      onPressed: () async {
                        final failure = await controller.update(look.id);
                        if (context.mounted) _lookNotice(context, failure);
                      },
                      child: Text(l10n.appearanceLooksSaveToLook),
                    ),
                  TextButton(
                    key: const ValueKey<String>('appearanceLookSaveNew'),
                    onPressed: () => unawaited(actions.nameDialog(context)),
                    child: Text(l10n.appearanceLooksSaveAsNew),
                  ),
                  TextButton(
                    key: actions.key('Discard'),
                    onPressed: () => unawaited(
                      actions.confirmDiscard(
                        context,
                        PresetPickerEntry(id: look.id, label: name),
                      ),
                    ),
                    child: Text(l10n.appearanceLooksRevert),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return inset
        ? Padding(
            padding: EdgeInsets.fromLTRB(
              AppearanceLayout.gutterOf(context),
              NavisSpace.md,
              AppearanceLayout.gutterOf(context),
              0,
            ),
            child: bar,
          )
        : bar;
  }
}

/// Looks at the top of the Colors page: four starter Looks, then the user's
/// saved Looks, as a wrapping row of chips.
///
/// Choosing a chip applies that Look's whole appearance through
/// [AppearanceLooksController] and offers Undo. Below the chips one row holds
/// "Save Current as New Look" at the start and, at the end, a ⋮ menu with
/// Rename and Delete for the shown saved Look (no menu for a starter or with
/// nothing shown). A changed appearance reads "`Look`*" on the Look it came
/// from and shows [AppearanceLookStatusBar] under the chips, whose Save as New
/// Look then stands in for the row's button; Save to Look writes that Look,
/// which is the stored selection, so it survives leaving the page and restarts,
/// and Revert re-applies it.
class AppearanceLooksOption extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<AppearanceLooksOption> createState() =>
      _AppearanceLooksOptionState();
}

class _AppearanceLooksOptionState extends ConsumerState<AppearanceLooksOption> {
  Future<void> _apply(String id, String name) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(appearanceLooksControllerProvider.notifier);
    final previous = await controller.apply(id);
    if (!mounted) return;
    if (previous == null) {
      return _lookNotice(context, PresetFailure.persistence);
    }
    showAppNotice(
      context,
      message: l10n.appearanceLooksApplied(name),
      duration: const Duration(seconds: 6),
      actionLabel: l10n.commonUndo,
      onAction: () async {
        final failure = await controller.restore(previous);
        if (mounted) _lookNotice(context, failure);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(appearanceLooksControllerProvider);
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
    final actions = _looksActions(context, ref);
    // The bar carries Save as New Look while the values are modified.
    final barShown = edited != null && names.containsKey(edited);
    // Starters are built in: only saved Looks can be renamed or deleted.
    final manage = isStarterAppearanceLookId(shown) || !names.containsKey(shown)
        ? null
        : PresetPickerEntry(id: shown!, label: names[shown]!);
    return HighlightedAppearanceOption(
      highlight: SetupHighlight.appearanceLooks,
      builder: (context, adornment) => AppearanceChoiceSection(
        title: l10n.appearanceLooksLabel,
        adornment: adornment,
        description: l10n.appearanceLooksSub,
        selector: Semantics(
          container: true,
          label: l10n.appearanceLooksPicker,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                key: const ValueKey<String>('appearanceLookChips'),
                spacing: NavisSpace.xs,
                runSpacing: NavisSpace.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  for (final look in looks)
                    _chip(context, look, names[look.id]!, settings, platform, (
                      selected: look.id == shown,
                      edited: look.id == edited,
                      // The current Look stays enabled (screen readers,
                      // focus); tapping it again does nothing.
                      onTap: look.id == selected
                          ? () {}
                          : () => unawaited(_apply(look.id, names[look.id]!)),
                    )),
                ],
              ),
              if (barShown) ...<Widget>[
                const SizedBox(height: NavisSpace.xs),
                const AppearanceLookStatusBar(),
              ],
              if (!barShown || manage != null)
                Row(
                  key: const ValueKey<String>('appearanceLookActionRow'),
                  children: <Widget>[
                    Expanded(
                      child: barShown
                          ? const SizedBox.shrink()
                          : Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton.icon(
                                key: const ValueKey<String>(
                                  'appearanceLookSaveNew',
                                ),
                                icon: const Icon(Icons.add),
                                label: Text(l10n.appearanceLooksSaveNew),
                                onPressed: () =>
                                    unawaited(actions.nameDialog(context)),
                              ),
                            ),
                    ),
                    if (manage != null)
                      PresetActionsMenu(
                        actions: actions,
                        showSaveNew: false,
                        manage: manage,
                      ),
                  ],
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
