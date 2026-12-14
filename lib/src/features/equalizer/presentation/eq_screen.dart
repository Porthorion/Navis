import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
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
/// settings inline below. One scrollable page: wide layouts put the hero and
/// curve beside Presets and Output, and both columns scroll together.
class EqualizerScreen extends ConsumerStatefulWidget {
  const new({super.key});
  @override
  ConsumerState<EqualizerScreen> createState() => EqualizerScreenState();
}

class EqualizerScreenState extends ConsumerState<EqualizerScreen> {
  EqController get controller => ref.read(equalizerProvider.notifier);
  AppLocalizations get l10n => AppLocalizations.of(context)!;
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

  /// The page's own context: below the notice frame when there is one, so
  /// toasts and dialogs opened from it reach a visible host.
  final _pageKey = GlobalKey();
  BuildContext get _host => _pageKey.currentContext ?? context;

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
    // The Mini Player fallback pushes this page on the root navigator, outside
    // the shell's notices: carry its own, so the delete Undo and import
    // errors still show.
    final page = Builder(key: _pageKey, builder: _page);
    return AppNoticeScope.maybeOf(context) == null
        ? EqNoticeFrame(child: page)
        : page;
  }

  Widget _page(BuildContext context) {
    final adaptive = resolveAdaptiveContextFor(context);
    final capabilities = ref.watch(eqCapabilitiesProvider);
    final async = capabilities.supported ? ref.watch(equalizerProvider) : null;
    // The same branches the body takes, so the sticky Edit bar is only up
    // while the body shows content (never over a spinner or the Retry).
    final value = async?.when(
      loading: () => null,
      error: (_, _) => null,
      data: (value) => value,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = _isWide(context, constraints.maxWidth);
        return Scaffold(
          appBar: AppBar(
            title: Text(l10n.eqTitle),
            leading: adaptive.useDesktopShell
                ? IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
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
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (_, _) => Center(
                    child: TextButton(
                      onPressed: () => ref.invalidate(equalizerProvider),
                      child: Text(l10n.commonRetry),
                    ),
                  ),
                  data: (value) => _body(value, wide: wide),
                ),
          // Phone and narrow pages: a sticky bar. Wide pages put the same button
          // under the curve.
          bottomNavigationBar: value == null || wide
              ? null
              : _stickyEdit(value),
        );
      },
    );
  }

  /// Two columns from a 760 page width, unless large text needs the room.
  bool _isWide(BuildContext context, double width) =>
      width >= 760 && MediaQuery.textScalerOf(context).scale(1) <= 1.4;

  Widget _stickyEdit(EqState value) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: SafeArea(
      child: Center(
        heightFactor: 1,
        // The content column's width, not the whole window's.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: _editButton(value),
          ),
        ),
      ),
    ),
  );

  Widget _editButton(EqState value) => FilledButton(
    key: const ValueKey('eq-edit'),
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
    onPressed: _edit,
    child: Text(
      value.hasDraft(value.workspaceId) ? l10n.eqResumeEditing : l10n.eqEdit,
    ),
  );

  Widget _body(EqState value, {required bool wide}) {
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
    // A draft over a saved preset shows that preset as a ghost curve; Custom
    // has nothing saved to compare against.
    final reference = hasDraft ? value.selected?.configuration : null;
    // Simple and Ten-band summaries show no filter count, so nothing is "added".
    final added = config.mode == EqMode.simple || config.mode == EqMode.tenBand
        ? 0
        : config.filters.length - (reference?.filters.length ?? 0);
    final summary = [
      [
        eqPresetSummary(l10n, config),
        if (reference != null && added > 0) l10n.eqFiltersAdded(added),
      ].join(' '),
      '${l10n.eqPreamp} ${eqSignedGain(config.preampDb)} dB',
      if (application != null)
        '${l10n.eqOutput} ${eqSignedGain(config.preampDb + application.headroomDb)} dB',
    ].join(' · ');
    final heroCard = MergeSemantics(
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
                          color: applied ? colors.primary : colors.outline,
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
    );
    final curve = // One button that keeps the curve's own label and value and says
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
                reference: reference,
                sampleRate: value.application?.responseSampleRate ?? 48000,
                height: 200,
                showCaption: false,
              ),
            ),
          ),
        );
    final summaryText = Text(
      summary,
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    Widget heading(String title) => Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(title, style: theme.textTheme.titleMedium),
      ),
    );
    final top = [
      heroCard,
      const SizedBox(height: 12),
      EqNotices(value),
      const CastNextTrackHint(),
      curve,
      const SizedBox(height: 12),
      summaryText,
      if (wide) ...[const SizedBox(height: 20), _editButton(value)],
    ];
    final library = [
      heading(l10n.eqPresets),
      EqPresetLibrary(
        onDeleted: _onDeleted,
        host: _host,
        importing: _importing,
      ),
    ];
    final output = [heading(l10n.eqOutput), const EqOutputSection()];
    return SingleChildScrollView(
      key: const ValueKey('eq-view'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 1120 : 640),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Column(children: top)),
                    const SizedBox(width: 32),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...library,
                          const SizedBox(height: 24),
                          ...output,
                        ],
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...top,
                    const SizedBox(height: 24),
                    ...library,
                    const SizedBox(height: 24),
                    ...output,
                  ],
                ),
        ),
      ),
    );
  }

  /// Offers Undo for a deleted preset as a toast: it centres on the app
  /// window, and the Output section no longer carries an Undo button.
  void _onDeleted(EqPreset preset) {
    if (!mounted) return;
    showAppNotice(
      _host,
      message: l10n.eqPresetDeleted(preset.name),
      actionLabel: l10n.commonUndo,
      onAction: () => unawaited(_owner.restorePreset(preset)),
    );
  }
}
