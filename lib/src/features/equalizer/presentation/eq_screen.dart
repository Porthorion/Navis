import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';
import 'package:navis/src/features/equalizer/presentation/eq_output_section.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_response_graph.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';

export 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart'
    show eqModeLabel;

/// The Equalizer page: what is active and how it sounds, with Edit opening the
/// full-window editor (`EqEditorScreen`) and the preset library and output
/// settings one tap away.
class EqualizerScreen extends ConsumerStatefulWidget {
  const new({super.key});
  @override
  ConsumerState<EqualizerScreen> createState() => EqualizerScreenState();
}

class EqualizerScreenState extends ConsumerState<EqualizerScreen> {
  EqController get controller => ref.read(equalizerProvider.notifier);
  AppLocalizations get l10n => AppLocalizations.of(context)!;
  EqPreset? _deletedPreset;
  final _importing = ValueNotifier(false);
  late final EqController _owner;

  @override
  void initState() {
    super.initState();
    _owner = controller;
  }

  @override
  void dispose() {
    unawaited(_owner.flushEdits());
    _importing.dispose();
    super.dispose();
  }

  bool _opening = false;

  /// One editor at a time: a second tap in the same frame (or while the
  /// route is up) does nothing.
  Future<void> _edit() async {
    if (_opening) return;
    _opening = true;
    try {
      await NavService.openEqualizerEditor(context);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final adaptive = resolveAdaptiveContextFor(context);
    final capabilities = ref.watch(eqCapabilitiesProvider);
    final async = capabilities.supported ? ref.watch(equalizerProvider) : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.eqTitle),
        leading: adaptive.useDesktopShell
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                // Returns to wherever the page was opened from (for example
                // the player), not always the Settings root.
                onPressed: () =>
                    unawaited(NavService.closeEqualizer(context, ref)),
                icon: const Icon(Icons.arrow_back),
              )
            : null,
      ),
      body: !capabilities.supported
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.eqUnavailable),
              ),
            )
          : async!.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => Center(
                child: TextButton(
                  onPressed: () => ref.invalidate(equalizerProvider),
                  child: Text(l10n.commonRetry),
                ),
              ),
              data: _body,
            ),
    );
  }

  Widget _body(EqState value) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final config = value.configuration;
    final hasDraft = value.hasDraft(value.workspaceId);
    final unsaved = hasDraft && !value.draftPersisted && !value.pending;
    final applied = value.application?.applied.enabled == true;
    final status = [
      eqApplicationStatusLabel(value, l10n),
      if (hasDraft && value.draftPersisted)
        l10n.eqDraftSaved
      else if (hasDraft && value.pending)
        l10n.eqDraftSaving
      else if (hasDraft)
        l10n.eqDraftNotSaved,
    ].join(' · ');
    final application = value.application;
    final summary = [
      eqPresetSummary(l10n, config),
      '${l10n.eqPreamp} ${eqSignedGain(config.preampDb)} dB',
      if (application != null)
        '${l10n.eqOutput} ${eqSignedGain(config.preampDb + application.headroomDb)} dB',
    ].join(' · ');
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          key: const ValueKey('eq-view'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          value.displayName(l10n.eqCustom),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: applied ? colors.primary : null,
                                border: Border.all(
                                  color: applied
                                      ? colors.primary
                                      : colors.outline,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                status,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: unsaved
                                      ? colors.error
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Semantics(
                    label: l10n.eqEnable,
                    child: NavisSwitch.adaptive(
                      key: const ValueKey('eq-enable'),
                      value: config.enabled,
                      onChanged: (enabled) =>
                          unawaited(controller.setEnabled(enabled: enabled)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            EqNotices(value),
            const CastNextTrackHint(),
            // One button that keeps the curve's own label and value and says
            // what activating it does (not a second plain "Edit" button).
            Semantics(
              button: true,
              label: l10n.eqResponse,
              value:
                  '${config.filters.length} filters, ${config.preampDb} dB preamp',
              hint: l10n.eqEditHint,
              onTap: _edit,
              excludeSemantics: true,
              child: GestureDetector(
                key: const ValueKey('eq-curve'),
                behavior: HitTestBehavior.opaque,
                onTap: _edit,
                child: Opacity(
                  opacity: config.enabled ? 1 : .5,
                  child: EqResponseGraph(
                    configuration: config,
                    sampleRate: value.application?.responseSampleRate ?? 48000,
                    height: 200,
                    showCaption: false,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              summary,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey('eq-edit'),
              onPressed: _edit,
              child: Text(hasDraft ? l10n.eqResumeEditing : l10n.eqEdit),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('eq-preset-picker'),
                    onPressed: _presets,
                    icon: const Icon(Icons.library_music_outlined),
                    label: Text(l10n.eqPresets),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('eq-output'),
                    onPressed: _settings,
                    icon: const Icon(Icons.tune),
                    label: Text(l10n.eqOutput),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _panel(WidgetBuilder builder) async {
    final adaptive = resolveAdaptiveContextFor(context);
    if (adaptive.desktopWide ||
        adaptive.adaptiveLayoutClass == AdaptiveLayoutClass.tabletExpanded) {
      await showDialog<void>(
        context: context,
        // The dialog sits on the root navigator above the shell's notices:
        // it carries its own, so import/rename errors show.
        builder: (context) => EqNoticeFrame(
          child: Dialog(
            child: SizedBox(
              width: 480,
              height: MediaQuery.sizeOf(context).height * .8,
              child: builder(context),
            ),
          ),
        ),
      );
    } else {
      await showNavisModalSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .8,
            child: builder(context),
          ),
        ),
      );
    }
  }

  Future<void> _presets() => _panel(
    (context) => EqPresetLibrary(
      close: () => Navigator.pop(context),
      onDeleted: _onDeleted,
      host: this.context,
      importing: _importing,
    ),
  );

  void _onDeleted(EqPreset preset) {
    if (mounted) setState(() => _deletedPreset = preset);
  }

  Future<void> _settings() => _panel(
    // The sheet is its own route: it re-reads [_deletedPreset] itself.
    (context) => StatefulBuilder(
      builder: (context, setSheet) => EqOutputSection(
        deletedPreset: _deletedPreset,
        onUndoDelete: () {
          if (mounted) setState(() => _deletedPreset = null);
          if (context.mounted) setSheet(() {});
        },
      ),
    ),
  );
}
