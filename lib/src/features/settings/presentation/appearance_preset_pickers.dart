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
import 'package:navis/src/features/settings/presentation/section_preview.dart';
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
  rename: l10n.appearancePresetRenameNamed,
  delete: l10n.appearancePresetDeleteNamed,
  deleteConfirm: l10n.appearancePresetDeleteConfirm,
  renameTitle: l10n.commonRename,
  nameField: nameField,
  cancel: l10n.commonCancel,
  save: l10n.commonSave,
  deleteAction: l10n.commonDelete,
  discard: l10n.eqDiscard,
  discardTitle: l10n.presetDiscardTitle,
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
/// row and [AppearanceLookPill].
PresetActions _looksActions(BuildContext context, WidgetRef ref) {
  final l10n = AppLocalizations.of(context)!;
  final controller = ref.read(appearanceLooksControllerProvider.notifier);
  // Taken now: saving can take the widget that asked (the pill) off the page.
  final notices = AppNoticeScope.maybeOf(context);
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
      saveNew: l10n.appearanceLooksSaveAsNew,
      nameField: l10n.appearanceLooksName,
    ),
    onSaveNew: (name) async {
      final result = await controller.saveAsNew(name);
      final failure = result.failure;
      if (failure != null) {
        return presetFailureMessage(l10n, failure, look: true);
      }
      notices?.show(
        message: l10n.appearanceLooksSavedAs(result.value!.name),
        duration: _kSavedNoticeDuration,
      );
      return null;
    },
    onDiscard: (id) async {
      if (await controller.revert(id) == null && context.mounted) {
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

/// Whether the values are on no Look: modified from one, or Custom.
/// [AppearanceLookPill] shows exactly then, except while they are still
/// the fresh-install defaults (the user has changed nothing to save).
bool appearanceLookBarShown(AppearanceLooksState state) =>
    state.selectedLookId == null &&
    !(state.atInstallDefaults && state.originLookId == null);

/// Height of [AppearanceLookPill].
const double _kLookPillHeight = 44;

/// The least the pill leaves its Look name before it gives up "Unsaved", then
/// the label of Save.
const double _kLookPillNameMin = 56;

/// An icon button of the pill, dense.
const double _kLookPillIcon = 36;

/// How long "Saved to" and "Saved as" stay up.
const Duration _kSavedNoticeDuration = Duration(seconds: 3);

/// What to do about values that are on no Look: a floating pill with a dot,
/// the Look's name and "Unsaved", then Discard (✕, confirmed), Save and a ⋮
/// with "Save as New Look…". Save writes a saved Look; on a starter it opens
/// the name dialog for a named copy ("Paper 2"); with no Look to come from
/// ("Custom") it is the only button and opens the name dialog. A saved Look's
/// Save shows "Saved to `Look`".
///
/// It reads the Looks controller, so every Appearance page shows the same pill
/// while the values differ from the Look's baseline (see
/// [AppearanceLookBaseline]) or match no Look, and nothing while they match
/// one. [AppearanceLookBarHost] floats it over the page.
class AppearanceLookPill extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appearanceLooksControllerProvider);
    if (!appearanceLookBarShown(state)) return const SizedBox.shrink();
    final look = [
      ...state.starters,
      ...state.looks,
    ].where((look) => look.id == state.originLookId).firstOrNull;
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final name = look == null ? null : _lookName(l10n, look);
    final starter = look != null && isStarterAppearanceLookId(look.id);
    final saved = look != null && !starter;
    final actions = _looksActions(context, ref);
    final controller = ref.read(appearanceLooksControllerProvider.notifier);
    final nextName = name == null
        ? ''
        : nextAppearanceLookName(name, state.looks.map((look) => look.name));
    final unsaved = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        key: const ValueKey<String>('appearanceLookPill'),
        color: theme.colorScheme.surfaceContainerHigh,
        elevation: 3,
        shape: StadiumBorder(
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _kLookPillHeight),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: NavisSpace.md,
              end: NavisSpace.xxs,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Room goes to the name first, down to its minimum: then
                // "Unsaved" goes, then the label of Save (a check icon).
                final unsavedWidth =
                    presetTextWidth(
                      context,
                      l10n.appearanceLooksUnsaved,
                      unsaved,
                    ) +
                    NavisSpace.xs;
                final saveWidth = presetSaveButtonWidth(
                  context,
                  l10n.commonSave,
                );
                // The dot, the gaps around it and the name, then the icons.
                final fixed =
                    3 * NavisSpace.xs +
                    (look == null ? 0 : _kLookPillIcon) +
                    (saved ? _kLookPillIcon : 0);
                bool fits(double rest) =>
                    constraints.maxWidth - fixed - rest >= _kLookPillNameMin;
                final showUnsaved = fits(unsavedWidth + saveWidth);
                final iconSave = !showUnsaved && !fits(saveWidth);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.primary,
                      ),
                      child: const SizedBox.square(dimension: NavisSpace.xs),
                    ),
                    const SizedBox(width: NavisSpace.xs),
                    Flexible(
                      child: Text(
                        name ?? l10n.appearancePresetCustom,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(width: NavisSpace.xs),
                    if (showUnsaved) ...<Widget>[
                      Text(
                        l10n.appearanceLooksUnsaved,
                        maxLines: 1,
                        style: unsaved,
                      ),
                      const SizedBox(width: NavisSpace.xs),
                    ],
                    ...presetEditedButtons(
                      context,
                      actions: actions,
                      saveKey: saved
                          ? actions.key('Update')
                          : const ValueKey<String>('appearanceLookSaveNew'),
                      discard: look == null
                          ? null
                          : PresetPickerEntry(id: look.id, label: name!),
                      dense: true,
                      iconSave: iconSave,
                      onSave: saved
                          ? () => unawaited(
                              _save(context, controller, look.id, name!),
                            )
                          // A starter's Save is a named copy, "Paper 2" to
                          // start with; Custom has no name to build on.
                          : () => unawaited(
                              actions.nameDialog(
                                context,
                                initialName: nextName,
                              ),
                            ),
                    ),
                    if (saved)
                      PresetActionsMenu(
                        actions: actions,
                        dense: true,
                        buttonKey: const ValueKey<String>(
                          'appearanceLookPillActions',
                        ),
                        saveNewName: nextName,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Writes the values to the saved Look [id] and says "Saved to `name`", or why
/// not. The pill leaves once the Look is saved, so the notice controller is
/// taken before the write.
Future<void> _save(
  BuildContext context,
  AppearanceLooksController controller,
  String id,
  String name,
) async {
  final l10n = AppLocalizations.of(context)!;
  final notices = AppNoticeScope.maybeOf(context);
  final failure = await controller.update(id);
  if (failure == null) {
    notices?.show(
      message: l10n.appearanceLooksSaved(name),
      duration: _kSavedNoticeDuration,
    );
  } else if (context.mounted) {
    _lookNotice(context, failure);
  }
}

/// An Appearance page with [AppearanceLookPill] floating over it, centred
/// [NavisSpace.xs] above the bottom dock (or the pane's bottom edge with
/// none); in the Settings pane, centred in the options column beside the
/// preview ([sectionPreviewOptionsWidth]). The pill takes no layout height; the page gets room under its last
/// row through the bottom padding instead, so it can scroll clear of the pill.
class AppearanceLookBarHost extends ConsumerWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(
      appearanceLooksControllerProvider.select(appearanceLookBarShown),
    );
    final media = MediaQuery.of(context);
    final gutter = AppearanceLayout.gutterOf(context);
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: MediaQuery(
            data: shown
                ? media.copyWith(
                    padding: media.padding.copyWith(
                      bottom:
                          media.padding.bottom +
                          _kLookPillHeight +
                          2 * NavisSpace.xs,
                    ),
                  )
                : media,
            child: child,
          ),
        ),
        if (shown)
          Positioned(
            left: 0,
            right: 0,
            bottom: media.padding.bottom + NavisSpace.xs,
            // In the Settings pane the pill belongs to the options column
            // (start-aligned, at most the page measure, beside the preview).
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: LayoutBuilder(
                builder: (context, constraints) => SizedBox(
                  width: sectionPreviewOptionsWidth(
                    context,
                    constraints.maxWidth,
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    child: const Align(
                      alignment: Alignment.bottomCenter,
                      heightFactor: 1,
                      child: AppearanceLookPill(),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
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
/// from. [AppearanceLookPill], floated over the page by
/// [AppearanceLookBarHost], then stands in for the row's Save button; its Save
/// writes that Look, which is the stored selection, so it survives leaving the
/// page and restarts, and its ✕ re-applies the Look.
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
      category: AppNoticeCategory.lookApplied,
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
    // The pill over the page carries Save as New Look while the values are
    // on no Look.
    final barShown = appearanceLookBarShown(state);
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
