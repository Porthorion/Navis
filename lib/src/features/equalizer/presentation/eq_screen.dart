import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_geometry.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';
import 'package:navis/src/features/equalizer/presentation/eq_output_section.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_response_graph.dart';
import 'package:navis/src/features/equalizer/presentation/eq_zones.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/routing/offline_glyph.dart';

export 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart'
    show eqModeLabel;

/// The Equalizer page: one preset card (selector, status, curve, Bass/Mids/
/// Treble means, Edit) over the output settings. Choose a Preset opens the
/// library in a sheet or popover; Edit opens the full-window editor
/// (`EqEditorScreen`). One column, capped and centred on wide windows.
class EqualizerScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  final SettingsSearchItem? focus;
  final String? focusOpt;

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
    _editFocus.dispose();
    super.dispose();
  }

  /// The page's own context: below the notice frame when there is one, so
  /// toasts and dialogs opened from it reach a visible host.
  final _pageKey = GlobalKey();
  BuildContext get _host => _pageKey.currentContext ?? context;

  bool _opening = false;

  /// Desktop edits inside the preset card (no route); the session's state
  /// lives in [_editorKey] so a resize reparent keeps it.
  bool _editing = false;
  final _editorKey = GlobalKey<EqEditorScreenState>();
  final _editFocus = FocusNode();

  void _endEdit({required bool refocus}) {
    if (!mounted) return;
    setState(() => _editing = false);
    if (refocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _editFocus.requestFocus();
      });
    }
  }

  /// One editor at a time: a second tap in the same frame (or while the
  /// route is up) does nothing.
  Future<void> _edit() async {
    if (resolveAdaptiveContextFor(context).useDesktopShell) {
      if (!_editing) setState(() => _editing = true);
      return;
    }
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
    final page = SettingsFocusScope(
      focus: widget.focus,
      opt: widget.focusOpt,
      child: Builder(key: _pageKey, builder: _page),
    );
    return AppNoticeScope.maybeOf(context) == null
        ? EqNoticeFrame(child: page)
        : page;
  }

  Widget _page(BuildContext context) {
    final adaptive = resolveAdaptiveContextFor(context);
    final capabilities = ref.watch(eqCapabilitiesProvider);
    final async = capabilities.supported ? ref.watch(equalizerProvider) : null;
    final value = async?.asData?.value;
    // An error, loading or unsupported body ends an inline session; the editor
    // disposal keeps the draft.
    if (value == null || async!.isLoading || async.hasError) _editing = false;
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
        actions: [
          const OfflineGlyph(),
          if (value != null) _enableSwitch(value),
        ],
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

  /// The master switch: one merged node for screen readers (label plus the
  /// toggled state).
  Widget _enableSwitch(EqState value) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 12),
    child: MergeSemantics(
      child: Semantics(
        label: l10n.eqEnable,
        child: NavisSwitch.adaptive(
          key: const ValueKey('eq-enable'),
          value: value.configuration.enabled,
          onChanged: (enabled) =>
              unawaited(controller.setEnabled(enabled: enabled)),
        ),
      ),
    ),
  );

  String _editLabel(EqState value) => value.hasDraft(value.workspaceId)
      ? l10n.eqResumeEditing
      : value.selected?.builtIn == true
      ? l10n.eqEditCopy
      : l10n.eqEditPreset;

  /// [inline] sizes the button to its label (beside the summary); otherwise it
  /// fills the row.
  Widget _editButton(EqState value, {bool inline = false}) =>
      SettingsSearchTarget(
        item: SettingsSearchItem.eqEdit,
        child: FilledButton.icon(
          key: const ValueKey('eq-edit'),
          focusNode: _editFocus,
          style: FilledButton.styleFrom(
            minimumSize: inline ? const Size(0, 52) : const Size.fromHeight(52),
          ),
          onPressed: _edit,
          icon: const Icon(Icons.edit_outlined),
          label: Text(_editLabel(value)),
        ),
      );

  /// The preset field: label and Built In tag over the name, a chevron at the
  /// end. Tapping opens Choose a Preset anchored to it.
  Widget _selector(EqState value) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = value.displayName(l10n.eqCustom);
    final builtIn = value.selected?.builtIn == true;
    return Builder(
      builder: (anchor) => Semantics(
        button: true,
        label: '${l10n.eqPresetLabel}, $name',
        hint: l10n.eqChoosePreset,
        onTap: () => unawaited(_choosePreset(anchor)),
        excludeSemantics: true,
        child: Material(
          shape: RoundedRectangleBorder(
            borderRadius: NavisShapeData.of(context).mdAll,
            side: BorderSide(color: colors.outline),
          ),
          clipBehavior: Clip.antiAlias,
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('eq-preset-picker'),
            onTap: () => unawaited(_choosePreset(anchor)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              Text(
                                l10n.eqPresetLabel,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              if (builtIn)
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.secondaryContainer,
                                    borderRadius: NavisRadius.smAll,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    child: Text(
                                      l10n.eqBuiltIn,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.onSecondaryContainer,
                                          ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.expand_more, color: colors.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Bass / Mids / Treble under the curve, each centred under its frequency
  /// span (the graph's own log mapping), LTR like the painter.
  Widget _zoneLabels() {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final names = {
      EqZone.bass: l10n.eqZoneBass,
      EqZone.mids: l10n.eqZoneMids,
      EqZone.treble: l10n.eqZoneTreble,
    };
    // Widths follow the graph's log axis (20 Hz - 20 kHz) inside its plot
    // insets, so each label sits under its own frequency span.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Padding(
        padding: EdgeInsets.only(
          left: EqGraphGeometry.plotInsets.left,
          right: EqGraphGeometry.plotInsets.right,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final MapEntry(key: zone, value: (low, high))
                in eqZoneSpans.entries)
              Expanded(
                flex: (math.log(high / low) / math.log(1000) * 10000).round(),
                child: Column(
                  children: [
                    Divider(
                      height: 1,
                      indent: 2,
                      endIndent: 2,
                      color: theme.colorScheme.outlineVariant,
                    ),
                    const SizedBox(height: 4),
                    Text(names[zone]!, style: style),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Three tonal boxes with the mean curve gain of each zone.
  Widget _chips(EqState value) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final means = eqZoneMeans(
      value.configuration,
      sampleRate: value.application?.responseSampleRate ?? 48000,
    );
    final names = {
      EqZone.bass: l10n.eqZoneBass,
      EqZone.mids: l10n.eqZoneMids,
      EqZone.treble: l10n.eqZoneTreble,
    };
    Widget chip(EqZone zone) {
      final mean = means?[zone];
      final rounded = mean == null ? 0.0 : (mean * 10).round() / 10;
      final text = mean == null
          ? '–'
          : rounded == 0
          ? '0.0'
          : '${rounded > 0 ? '+' : '-'}${rounded.abs().toStringAsFixed(1)}';
      return Expanded(
        child: Semantics(
          key: ValueKey('eq-chip-${zone.name}'),
          label: names[zone],
          value: mean == null ? null : '$text dB',
          excludeSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: NavisShapeData.of(context).mdAll,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Column(
                children: [
                  Text(names[zone]!, style: theme.textTheme.labelMedium),
                  Text.rich(
                    TextSpan(
                      text: text,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: rounded > 0.05 ? colors.primary : null,
                      ),
                      children: [
                        if (mean != null)
                          TextSpan(
                            text: ' dB',
                            style: theme.textTheme.labelSmall,
                          ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Opacity(
      opacity: value.configuration.enabled ? 1 : .5,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            chip(EqZone.bass),
            const SizedBox(width: 8),
            chip(EqZone.mids),
            const SizedBox(width: 8),
            chip(EqZone.treble),
          ],
        ),
      ),
    );
  }

  static const _twoColumnPane = 720.0;
  static const _twoColumnEditPane = 900.0;

  /// Phones keep one column (the preset card, then the Output heading and
  /// section). Desktop and tablets give the Output section its own card, and
  /// put the two cards side by side from a 720 wide page (a 1280 desktop window
  /// leaves ~760), or 900 while editing inline so 10 faders keep 48 px columns
  /// (text scale <= 1.4).
  Widget _body(EqState value) => LayoutBuilder(
    builder: (context, constraints) {
      final phone = resolveAdaptiveContextFor(context).isPhoneFormFactor;
      final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
      final pane = constraints.maxWidth;
      final twoColumns =
          !phone &&
          pane >= (_editing ? _twoColumnEditPane : _twoColumnPane) &&
          scale <= 1.4;
      final outputWidth = (pane * .4).clamp(320.0, 400.0);
      // Page padding 16 + 16, the 24 gap and the card's own 16 + 16 padding.
      final contentWidth = math.min(pane - 32, 1280);
      final curveHeight = twoColumns
          ? ((contentWidth - 24 - outputWidth - 32) * .55).clamp(200.0, 360.0)
          : 200.0;
      final innerWidth =
          (twoColumns
              ? contentWidth - 24 - outputWidth
              : math.min(contentWidth, 720)) -
          32;
      final card = _presetCard(
        value,
        wide: !phone,
        curveHeight: curveHeight,
        // The summary needs room beside the button: stack at large text or
        // in a narrow card.
        stackEdit: scale > 1.3 || innerWidth < 380,
      );
      final Widget content;
      if (phone) {
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            card,
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  l10n.eqOutput,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            const EqOutputSection(),
          ],
        );
      } else if (twoColumns) {
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: card),
            const SizedBox(width: 24),
            SizedBox(width: outputWidth, child: _outputCard()),
          ],
        );
      } else {
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [card, const SizedBox(height: 24), _outputCard()],
        );
      }
      return SingleChildScrollView(
        key: const ValueKey('eq-view'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: twoColumns ? 1280 : 720),
            child: content,
          ),
        ),
      );
    },
  );

  /// The Output section in a card of its own (desktop and tablets).
  Widget _outputCard() => Card(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    margin: EdgeInsets.zero,
    shape: const RoundedRectangleBorder(borderRadius: NavisRadius.xlAll),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.eqOutput,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          EqOutputSection(editing: _editing),
        ],
      ),
    ),
  );

  Widget _presetCard(
    EqState value, {
    required bool wide,
    required double curveHeight,
    required bool stackEdit,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final config = value.configuration;
    final hasDraft = value.hasDraft(value.workspaceId);
    final unsaved = hasDraft && !value.draftPersisted && !value.pending;
    final applied = value.application?.applied.enabled == true;
    final status = [
      if (config.enabled)
        l10n.eqStatusOn(eqApplicationStatusLabel(value, l10n))
      else
        l10n.eqStatusOff,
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
    final builtIn = value.selected?.builtIn == true;
    final summary = [
      if (builtIn) l10n.eqBuiltIn,
      [
        eqPresetSummary(l10n, config),
        if (reference != null && added > 0) l10n.eqFiltersAdded(added),
      ].join(' '),
      '${l10n.eqPreamp} ${eqSignedGain(config.preampDb)} dB',
      if (application != null)
        '${l10n.eqOutput} ${eqSignedGain(config.preampDb + application.headroomDb)} dB',
    ].join(' · ');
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
                height: curveHeight,
                showCaption: false,
              ),
            ),
          ),
        );
    final summaryText = Text(
      summary,
      textAlign: wide ? TextAlign.start : TextAlign.center,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    final card = Card(
      color: colors.surfaceContainerLow,
      margin: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(borderRadius: NavisRadius.xlAll),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_editing)
              EqEditorScreen(key: _editorKey, onExit: _endEdit)
            else ...[
              // Search lands here with a preset id as `opt`: the row lights
              // and says which preset to pick; nothing is applied.
              SettingsSearchTarget(
                item: SettingsSearchItem.eqPreset,
                chooses: (opt) => opt == l10n.eqFindInAutoEq
                    ? opt
                    : value.allPresets
                          .where((p) => p.id == opt)
                          .firstOrNull
                          ?.name,
                child: _selector(value),
              ),
              const SizedBox(height: 12),
              MergeSemantics(
                child: Row(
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
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: unsaved
                              ? colors.error
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              EqNotices(value),
              const CastNextTrackHint(),
              curve,
              _zoneLabels(),
              const SizedBox(height: 12),
              _chips(value),
              const SizedBox(height: 12),
              if (wide && !stackEdit)
                Row(
                  children: [
                    Expanded(child: summaryText),
                    const SizedBox(width: 16),
                    _editButton(value, inline: true),
                  ],
                )
              else
                summaryText,
              if (builtIn) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.eqBuiltInNote,
                  textAlign: wide ? TextAlign.start : TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (!wide || stackEdit) ...[
                const SizedBox(height: 16),
                _editButton(value),
              ],
            ],
          ],
        ),
      ),
    );
    return card;
  }

  /// Choose a Preset: a bottom sheet on phones, a popover anchored to the
  /// field on wider windows. Tapping a preset applies it and closes it.
  Future<void> _choosePreset(BuildContext anchor) {
    final adaptive = resolveAdaptiveContextFor(anchor);
    final popover = adaptive.desktopRuntime || !adaptive.isPhoneFormFactor;
    final box = anchor.findRenderObject();
    // The popover is as wide as the field it opens from.
    final fieldWidth = box is RenderBox && box.hasSize ? box.size.width : 420.0;
    return showNavisModalSheet<void>(
      context: context,
      anchorContext: anchor,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      popoverWidth: fieldWidth.clamp(360.0, 560.0),
      popoverSemanticsLabel: l10n.eqChoosePreset,
      popoverReturnsFocus: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // A popover opens from the field already labelled Preset: no
                // title or hint (it is still named for screen readers).
                if (!popover) ...[
                  Semantics(
                    header: true,
                    child: Text(
                      l10n.eqChoosePreset,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.eqChoosePresetHint,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                EqPresetLibrary(
                  onDeleted: _onDeleted,
                  host: _host,
                  importing: _importing,
                  // Once: a second tap during the exit animation must not pop
                  // the page underneath.
                  onSelected: () {
                    if (ModalRoute.of(sheetContext)?.isCurrent ?? false) {
                      Navigator.of(sheetContext).pop();
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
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
