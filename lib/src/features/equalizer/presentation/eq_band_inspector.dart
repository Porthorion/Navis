import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_menu_picker.dart';
import 'package:flutter/services.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_fader_bank.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_editor.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_geometry.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';
import 'package:navis/src/features/equalizer/presentation/eq_zones.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/routing/desktop_commands.dart' show EscapeClearsText;
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Parameter identifiers shared by value tiles, exact entry and diagnostics.
abstract final class EqParameter {
  static const frequency = 'frequency';
  static const gain = 'gain';
  static const q = 'q';
  static const preamp = 'preamp';

  static String label(AppLocalizations l10n, String parameter) =>
      switch (parameter) {
        frequency => l10n.eqFrequency,
        gain => l10n.eqGain,
        q => l10n.eqQ,
        _ => l10n.eqPreamp,
      };

  static String unit(String parameter) => switch (parameter) {
    frequency => 'Hz',
    q => '',
    _ => 'dB',
  };

  static int decimals(String parameter) => parameter == q ? 3 : 2;

  static (double, double) range(String parameter) => switch (parameter) {
    frequency => (20, 20000),
    q => (.1, 20),
    preamp => (-60, 24),
    _ => (-24, 24),
  };

  /// Readouts trim zeros and show at most two (Q: three) decimals.
  static String readout(String parameter, double value) =>
      parameter == gain || parameter == preamp
      ? eqSignedGain(value)
      : eqNumber(value, decimals: decimals(parameter));
}

/// The inset the inspector's flat rows keep, for the controls that are not rows.
const _inset = EdgeInsetsDirectional.symmetric(horizontal: 16);

/// Width of the fade at the end of the scrolling band strip.
const double _stripFade = 24;

/// Every band in authored order; the only band selector besides the graph.
class EqBandStrip extends StatefulWidget {
  const new({
    required this.filters,
    required this.selected,
    required this.onSelect,
    this.enabled = true,
    this.wrap = false,
    super.key,
  });

  final List<EqFilter> filters;
  final int? selected;
  final ValueChanged<int> onSelect;
  final bool enabled;

  /// Wide inspectors show every band; phones scroll horizontally.
  final bool wrap;

  @override
  State<EqBandStrip> createState() => _EqBandStripState();
}

class _EqBandStripState extends State<EqBandStrip> {
  final _scroll = ScrollController();
  final _chips = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(EqBandStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected ||
        oldWidget.filters.length != widget.filters.length) {
      _reveal();
    }
  }

  void _reveal() {
    if (widget.wrap) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _chips[widget.selected]?.currentContext;
      if (!mounted || chip == null) return;
      Scrollable.ensureVisible(
        chip,
        alignment: .5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _chip(BuildContext context, int i) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final filter = widget.filters[i];
    final selected = i == widget.selected;
    final colorStyle = NavisColorStyleData.of(context);
    final selectedFill = colorStyle.tonalControlFill(colors);
    final foreground = selected
        ? colorStyle.onTonalControlFill(colors)
        : colors.onSurface;
    return KeyedSubtree(
      key: ValueKey('eq-band-chip-$i'),
      child: ChoiceChip(
        key: _chips.putIfAbsent(i, GlobalKey.new),
        showCheckmark: false,
        selected: selected,
        selectedColor: selectedFill,
        side: BorderSide(
          color: selected
              ? selectedFill
              : filter.enabled
              ? colors.outlineVariant
              : colors.outlineVariant.withValues(alpha: .5),
        ),
        visualDensity: VisualDensity.compact,
        onSelected: widget.enabled ? (_) => widget.onSelect(i) : null,
        label: Semantics(
          label:
              '${l10n.eqBand(i + 1)}, ${eqNumber(filter.frequencyHz)} Hz, ${eqBandSummary(l10n, filter)}',
          child: ExcludeSemantics(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${i + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: ' · ${eqShortFrequency(filter.frequencyHz)}'),
                ],
              ),
              style: TextStyle(
                color: filter.enabled
                    ? foreground
                    : foreground.withValues(alpha: .6),
                decoration: filter.enabled ? null : TextDecoration.lineThrough,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chips = [
      for (var i = 0; i < widget.filters.length; i++) _chip(context, i),
    ];
    return Semantics(
      container: true,
      label: l10n.eqBands,
      child: widget.wrap
          ? Wrap(spacing: 6, runSpacing: 6, children: chips)
          // At most 32 chips: building them eagerly keeps every chip
          // addressable for ensureVisible and keyboard traversal.
          : Listener(
              onPointerSignal: _wheel,
              // The strip's end padding is as wide as the fade, so the last
              // chip scrolls clear of it and only a cut-off chip is faded.
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: const [
                    Colors.black,
                    Colors.black,
                    Colors.transparent,
                  ],
                  stops: [0, 1 - _stripFade / rect.width, 1],
                ).createShader(rect, textDirection: Directionality.of(context)),
                child: Scrollbar(
                  controller: _scroll,
                  child: SingleChildScrollView(
                    key: const ValueKey('eq-band-strip'),
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsetsDirectional.only(
                      bottom: 6,
                      end: _stripFade,
                    ),
                    child: Row(
                      children: [
                        for (var i = 0; i < chips.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          chips[i],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  /// Lets a vertical mouse wheel scroll the horizontal strip on desktop.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    final delta = event.scrollDelta.dx != 0
        ? event.scrollDelta.dx
        : event.scrollDelta.dy;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final position = _scroll.position;
      _scroll.jumpTo(
        (position.pixels + delta).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    });
  }
}

/// A flat label/value row that opens exact entry, or explains why it is fixed.
class EqParameterTile extends StatelessWidget {
  const new({
    required this.parameter,
    required this.value,
    this.onPressed,
    this.fixed = false,
    this.notApplicable = false,
    super.key,
  });

  final String parameter;
  final double value;
  final VoidCallback? onPressed;
  final bool fixed;
  final bool notApplicable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final editable = onPressed != null;
    final unit = EqParameter.unit(parameter);
    final hint = editable
        ? l10n.eqEnterExact
        : fixed
        ? l10n.eqFixedInMode
        : null;
    final readout = EqParameter.readout(parameter, value);
    final text =
        '$readout${unit.isEmpty ? '' : ' $unit'}${fixed ? ' · ${l10n.eqFixed}' : ''}';
    return Semantics(
      hint: hint,
      child: ListTile(
        key: ValueKey('eq-input-$parameter'),
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
        title: Text(EqParameter.label(l10n, parameter)),
        subtitle: Text(
          notApplicable ? l10n.eqNotApplicable : text,
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
        trailing: editable
            ? const Icon(Icons.chevron_right)
            : fixed
            ? NavisTooltip(
                message: l10n.eqFixedInMode,
                excludeFromSemantics: true,
                child: Icon(Icons.info_outline, color: colors.onSurfaceVariant),
              )
            : null,
        onTap: onPressed,
      ),
    );
  }
}

/// A compact label/value cell for the docked panel: the same exact-entry
/// target as [EqParameterTile], three to a row.
class EqParameterCell extends StatelessWidget {
  const new({
    required this.parameter,
    required this.value,
    this.onPressed,
    this.fixed = false,
    this.notApplicable = false,
    super.key,
  });

  final String parameter;
  final double value;
  final VoidCallback? onPressed;
  final bool fixed;
  final bool notApplicable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final unit = EqParameter.unit(parameter);
    final text = notApplicable
        ? l10n.eqNotApplicable
        : '${EqParameter.readout(parameter, value)}${unit.isEmpty ? '' : ' $unit'}';
    return Semantics(
      container: true,
      button: onPressed != null,
      enabled: onPressed != null,
      hint: onPressed != null
          ? l10n.eqEnterExact
          : fixed
          ? l10n.eqFixedInMode
          : null,
      child: Material(
        key: ValueKey('eq-input-$parameter'),
        color: colors.surfaceContainerHighest,
        borderRadius: NavisRadius.mdAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  EqParameter.label(l10n, parameter),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  fixed ? '$text · ${l10n.eqFixed}' : text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: onPressed == null ? colors.onSurfaceVariant : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The drag handle on top of the docked band panel: a swipe up expands it, a
/// swipe down collapses it. The chevrons are the accessible way (they have
/// their own buttons), so the handle itself is hidden from screen readers.
class EqDockHandle extends StatelessWidget {
  const new({required this.expanded, required this.onChanged, super.key});

  final bool expanded;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: GestureDetector(
        key: const ValueKey('eq-panel-handle'),
        behavior: HitTestBehavior.opaque,
        onVerticalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity < -150 && !expanded) onChanged(true);
          if (velocity > 150 && expanded) onChanged(false);
        },
        child: SizedBox(
          height: 24,
          child: Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colors.outline,
                borderRadius: NavisRadius.pillAll,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Logarithmic Q control with plain-language direction labels.
class EqQControl extends StatelessWidget {
  const new({
    required this.q,
    required this.onBegin,
    required this.onChanged,
    required this.onEnd,
    required this.onCancel,
    this.enabled = true,
    super.key,
  });

  final double q;
  final VoidCallback onBegin;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;
  final VoidCallback onCancel;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Row(
      children: [
        Text(l10n.eqWider, style: style),
        Expanded(
          child: Listener(
            onPointerCancel: enabled ? (_) => onCancel() : null,
            child: NavisSlider(
              sliderKey: const ValueKey('eq-graph-q'),
              value: EqGraphGeometry.qPosition(q).clamp(0, 1),
              label: 'Q ${eqNumber(q, decimals: 3)}',
              semanticFormatterCallback: (value) =>
                  '${l10n.eqBandwidth}, Q ${eqNumber(EqGraphGeometry.qAt(value), decimals: 3)}',
              onChangeStart: enabled ? (_) => onBegin() : null,
              onChanged: enabled
                  ? (value) => onChanged(EqGraphGeometry.qAt(value))
                  : null,
              onChangeEnd: enabled ? (_) => onEnd() : null,
            ),
          ),
        ),
        Text(l10n.eqNarrower, style: style),
      ],
    );
  }
}

/// The selected band's parameters and band-level actions.
class EqBandInspector extends StatelessWidget {
  const new({
    required this.configuration,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
    required this.onUpdateBand,
    required this.onAddBand,
    required this.onDeleteBand,
    required this.onEditAdvanced,
    required this.onQBegin,
    required this.onQChanged,
    required this.onQEnd,
    required this.onQCancel,
    this.showPreamp = false,
    this.dock = false,
    this.collapsed = false,
    this.onToggle,
    this.wide = false,
    this.embedded = false,
    super.key,
  });

  final EqConfiguration configuration;
  final int? selected;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> onEdit;
  final void Function(int index, EqFilter filter) onUpdateBand;
  final VoidCallback onAddBand;
  final VoidCallback onDeleteBand;
  final VoidCallback onEditAdvanced;
  final VoidCallback onQBegin;
  final ValueChanged<double> onQChanged;
  final VoidCallback onQEnd;
  final VoidCallback onQCancel;

  /// Shown only when the graph toolbar (and its preamp control) is hidden.
  final bool showPreamp;

  /// The portrait phone panel: Frequency, Gain and Q as three cells under the
  /// band strip instead of three rows.
  final bool dock;

  /// With [dock]: only the strip, the cells and a one-line summary show.
  /// [onToggle] expands or collapses the panel.
  final bool collapsed;
  final VoidCallback? onToggle;
  final bool wide;

  /// Inside a page that scrolls (the desktop inline editor): the list sizes to
  /// its content and never scrolls on its own.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    Widget bandSwitch(EqFilter filter) => _BandSwitch(
      value: filter.enabled,
      onChanged: (enabled) =>
          onUpdateBand(selected!, filter.copyWith(enabled: enabled)),
    );
    return LayoutBuilder(
      builder: (context, constraints) => _controls(
        context,
        // Wrapping every chip only helps when the values stay in view.
        wrapBands:
            wide &&
            configuration.filters.length <= 16 &&
            constraints.maxHeight >= 420,
        bandSwitch: bandSwitch,
      ),
    );
  }

  Widget _controls(
    BuildContext context, {
    required bool wrapBands,
    required Widget Function(EqFilter filter) bandSwitch,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final advanced = configuration.mode == EqMode.advanced;
    final filter = selected == null ? null : configuration.filters[selected!];
    final strip = configuration.filters.isEmpty
        ? null
        : Padding(
            padding: dock
                ? const EdgeInsetsDirectional.only(start: 16)
                : EdgeInsets.zero,
            child: EqBandStrip(
              filters: configuration.filters,
              selected: selected,
              onSelect: onSelect,
              wrap: wrapBands,
            ),
          );
    final stripRow = !dock || collapsed
        ? strip
        : Row(
            children: [
              Expanded(child: strip ?? const SizedBox.shrink()),
              IconButton(
                key: const ValueKey('eq-band-panel-toggle'),
                tooltip: l10n.eqHideBandControls,
                onPressed: onToggle,
                icon: const Icon(Icons.expand_more),
              ),
            ],
          );
    return ListView(
      key: const ValueKey('eq-band-controls'),
      shrinkWrap: embedded || (dock && collapsed),
      physics: embedded ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        ?stripRow,
        const SizedBox(height: 8),
        if (filter != null) ...[
          if (!dock)
            AppearanceHeading(
              title: l10n.eqBand(selected! + 1),
              level: AppearanceHeadingLevel.section,
              topPadding: 8,
              bottomPadding: 0,
            ),
          ...(dock ? _cells(filter, advanced) : _tiles(filter, advanced)),
          if (dock && collapsed)
            _summary(context, filter, advanced)
          else ...[
            if (advanced) ...[
              const SizedBox(height: 4),
              Padding(
                padding: _inset,
                child: EqQControl(
                  q: filter.q,
                  onBegin: onQBegin,
                  onChanged: onQChanged,
                  onEnd: onQEnd,
                  onCancel: onQCancel,
                ),
              ),
            ],
            const SizedBox(height: 4),
            if (advanced)
              Padding(
                padding: _inset,
                child: Row(
                  children: [
                    Expanded(
                      child: NavisMenuPicker<EqFilterType>(
                        key: ValueKey('eq-type-$selected-${filter.type}'),
                        style: NavisMenuPickerStyle.field,
                        label: l10n.eqType,
                        value: filter.type,
                        options: [
                          for (final type in EqFilterType.values)
                            NavisMenuOption(
                              value: type,
                              label: eqFilterTypeLabel(l10n, type),
                            ),
                        ],
                        onSelected: (type) => onUpdateBand(
                          selected!,
                          filter.copyWith(type: type),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(child: bandSwitch(filter)),
                  ],
                ),
              )
            else ...[
              NavisSwitchListTile(
                key: const ValueKey('eq-band-enabled'),
                adaptive: true,
                contentPadding: const EdgeInsetsDirectional.symmetric(
                  horizontal: 16,
                ),
                title: Text(l10n.eqBandEnabled),
                value: filter.enabled,
                onChanged: (enabled) =>
                    onUpdateBand(selected!, filter.copyWith(enabled: enabled)),
              ),
              ListTile(
                key: const ValueKey('eq-edit-advanced'),
                contentPadding: const EdgeInsetsDirectional.symmetric(
                  horizontal: 16,
                ),
                leading: const Icon(Icons.tune),
                title: Text(l10n.eqEditAdvanced),
                trailing: const Icon(Icons.chevron_right),
                onTap: onEditAdvanced,
              ),
            ],
          ],
        ] else
          Padding(
            padding: _inset.add(const EdgeInsets.symmetric(vertical: 12)),
            child: Text(l10n.eqNoBands, style: theme.textTheme.bodyMedium),
          ),
        if (advanced && (!(dock && collapsed) || filter == null)) ...[
          const SizedBox(height: 8),
          Padding(
            padding: _inset,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('eq-add-band'),
                  onPressed:
                      configuration.filters.length <
                          EqConfiguration.maximumFilters
                      ? onAddBand
                      : null,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.eqAddBand),
                ),
                if (filter != null)
                  TextButton.icon(
                    key: const ValueKey('eq-delete-band'),
                    onPressed: onDeleteBand,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l10n.eqDeleteBand),
                  ),
              ],
            ),
          ),
        ],
        if (showPreamp && !(dock && collapsed)) ...[
          EqParameterTile(
            parameter: EqParameter.preamp,
            value: configuration.preampDb,
            onPressed: () => onEdit(EqParameter.preamp),
          ),
        ],
        if (!(dock && collapsed)) ...[
          const SizedBox(height: 12),
          Padding(
            padding: _inset,
            child: Text(
              l10n.eqGraphDescription,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _tiles(EqFilter filter, bool advanced) => [
    EqParameterTile(
      parameter: EqParameter.frequency,
      value: filter.frequencyHz,
      fixed: !advanced,
      onPressed: advanced ? () => onEdit(EqParameter.frequency) : null,
    ),
    EqParameterTile(
      parameter: EqParameter.gain,
      value: filter.gainDb,
      notApplicable: !filter.usesGain,
      onPressed: filter.usesGain ? () => onEdit(EqParameter.gain) : null,
    ),
    EqParameterTile(
      parameter: EqParameter.q,
      value: filter.q,
      fixed: !advanced,
      onPressed: advanced ? () => onEdit(EqParameter.q) : null,
    ),
  ];

  List<Widget> _cells(EqFilter filter, bool advanced) => [
    Padding(
      padding: _inset,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: EqParameterCell(
                parameter: EqParameter.frequency,
                value: filter.frequencyHz,
                fixed: !advanced,
                onPressed: advanced
                    ? () => onEdit(EqParameter.frequency)
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: EqParameterCell(
                parameter: EqParameter.gain,
                value: filter.gainDb,
                notApplicable: !filter.usesGain,
                onPressed: filter.usesGain
                    ? () => onEdit(EqParameter.gain)
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: EqParameterCell(
                parameter: EqParameter.q,
                value: filter.q,
                fixed: !advanced,
                onPressed: advanced ? () => onEdit(EqParameter.q) : null,
              ),
            ),
          ],
        ),
      ),
    ),
  ];

  /// The collapsed panel's last row: what the hidden controls are set to, and
  /// the way to show them.
  Widget _summary(BuildContext context, EqFilter filter, bool advanced) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = filter.enabled ? l10n.eqBandEnabled : l10n.eqBandOff;
    final text = advanced
        ? [
            eqFilterTypeLabel(l10n, filter.type),
            l10n.eqBandwidth,
            state,
          ].join(' · ')
        : '$state · ${l10n.eqEditAdvanced}';
    return Semantics(
      button: true,
      label: '${l10n.eqShowBandControls}, $text',
      excludeSemantics: true,
      child: InkWell(
        key: const ValueKey('eq-band-panel-toggle'),
        onTap: onToggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: _inset,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.expand_less),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BandSwitch extends StatelessWidget {
  const new({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(l10n.eqBandEnabled, maxLines: 2)),
          const SizedBox(width: 8),
          NavisSwitch.adaptive(
            key: const ValueKey('eq-band-enabled'),
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// The selected fader's panel: its name and Band On, Gain with − and +, the
/// preamp (the graph toolbar that normally carries it is not shown with
/// faders) and the way into Advanced.
class EqFaderPanel extends StatelessWidget {
  const new({
    required this.configuration,
    required this.selected,
    required this.onUpdateBand,
    required this.onStep,
    required this.onEdit,
    required this.onEditAdvanced,
    this.showStepper = true,
    super.key,
  });

  /// False on desktop, where wheel, drag and typing replace the − / + row.
  final bool showStepper;
  final EqConfiguration configuration;
  final int? selected;
  final void Function(int index, EqFilter filter) onUpdateBand;
  final ValueChanged<double> onStep;
  final ValueChanged<String> onEdit;
  final VoidCallback onEditAdvanced;

  /// Title and Band On side by side; at large text or on a narrow panel the
  /// switch drops under the title, so neither is cut ("Band Enabled").
  Widget _bandHeader(
    BuildContext context, {
    required Widget title,
    required Widget toggle,
  }) {
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (large || constraints.maxWidth < 300) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title,
              Align(alignment: AlignmentDirectional.centerEnd, child: toggle),
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(flex: 2, child: title),
            const SizedBox(width: 12),
            Flexible(flex: 3, child: toggle),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final index = selected;
    final filter = index == null ? null : configuration.filters[index];
    return Column(
      key: const ValueKey('eq-fader-panel'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (filter != null) ...[
          Padding(
            padding: _inset,
            child: _bandHeader(
              context,
              title: Text(
                l10n.eqBandLabel(
                  eqZoneLabel(l10n, eqZoneOf(filter.frequencyHz)),
                  eqShortFrequencyWithUnit(filter.frequencyHz),
                ),
                style: theme.textTheme.titleSmall,
              ),
              toggle: _BandSwitch(
                value: filter.enabled,
                onChanged: (enabled) =>
                    onUpdateBand(index!, filter.copyWith(enabled: enabled)),
              ),
            ),
          ),
          if (showStepper) ...[
            const SizedBox(height: 8),
            Padding(
              padding: _inset,
              child: Row(
                children: [
                  IconButton.filledTonal(
                    key: const ValueKey('eq-fader-minus'),
                    tooltip: l10n.eqDecreaseGain,
                    constraints: const BoxConstraints.tightFor(
                      width: 56,
                      height: 56,
                    ),
                    onPressed: filter.usesGain && filter.gainDb > -24
                        ? () => onStep(-.5)
                        : null,
                    icon: const Icon(Icons.remove),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: l10n.eqGain,
                      value: '${eqFaderGain(filter.gainDb)} dB',
                      hint: l10n.eqEnterExact,
                      excludeSemantics: true,
                      child: Material(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(NavisRadius.lg),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('eq-fader-gain'),
                          onTap: filter.usesGain
                              ? () => onEdit(EqParameter.gain)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.eqGain,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                      Text(
                                        '${eqFaderGain(filter.gainDb)} dB',
                                        style: theme.textTheme.headlineSmall
                                            ?.copyWith(
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.edit_outlined,
                                  size: 20,
                                  color: colors.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton.filledTonal(
                    key: const ValueKey('eq-fader-plus'),
                    tooltip: l10n.eqIncreaseGain,
                    constraints: const BoxConstraints.tightFor(
                      width: 56,
                      height: 56,
                    ),
                    onPressed: filter.usesGain && filter.gainDb < 24
                        ? () => onStep(.5)
                        : null,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
          ],
        ],
        const SizedBox(height: 4),
        EqParameterTile(
          parameter: EqParameter.preamp,
          value: configuration.preampDb,
          onPressed: () => onEdit(EqParameter.preamp),
        ),
        ListTile(
          key: const ValueKey('eq-edit-advanced'),
          contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          leading: const Icon(Icons.tune),
          title: Text(l10n.eqEditAdvanced),
          trailing: const Icon(Icons.chevron_right),
          onTap: onEditAdvanced,
        ),
      ],
    );
  }
}

/// Inline exact entry. The page keeps ownership of text, preview and commit.
class EqNumberEditor extends StatelessWidget {
  const new({
    required this.parameter,
    required this.bandNumber,
    required this.controller,
    required this.focusNode,
    required this.error,
    required this.onChanged,
    required this.onSubmitted,
    required this.onCancel,
    required this.onNudge,
    this.dense = false,
    super.key,
  });

  final String parameter;
  final int? bandNumber;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String? error;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onCancel;
  final ValueChanged<int> onNudge;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (minimum, maximum) = EqParameter.range(parameter);
    final unit = EqParameter.unit(parameter);
    final label = EqParameter.label(l10n, parameter);
    String bound(double value) =>
        unit.isEmpty ? eqNumber(value) : '${eqNumber(value)} $unit';
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): _CancelNumberIntent(),
      },
      child: Actions(
        actions: {
          _CancelNumberIntent: CallbackAction<_CancelNumberIntent>(
            onInvoke: (_) {
              onCancel();
              return null;
            },
          ),
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  // Escape cancels the number; the shell keeps out of its way.
                  child: EscapeClearsText(
                    child: TextFormField(
                      key: ValueKey('eq-edit-$parameter'),
                      controller: controller,
                      focusNode: focusNode,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      textInputAction: TextInputAction.done,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        labelText: bandNumber == null
                            ? label
                            : l10n.eqEditingValue(
                                l10n.eqBand(bandNumber!),
                                label,
                              ),
                        suffixText: unit,
                        helperText: l10n.eqRange(
                          bound(minimum),
                          bound(maximum),
                        ),
                        helperMaxLines: 2,
                        errorText: error,
                        errorMaxLines: 3,
                      ),
                      onChanged: onChanged,
                      onFieldSubmitted: (_) => onSubmitted(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: IconButton.filledTonal(
                    style: NavisColorStyleData.tonalStyleOf(context),
                    tooltip: l10n.eqDecrease,
                    onPressed: () => onNudge(-1),
                    icon: const Icon(Icons.remove),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: IconButton.filledTonal(
                    style: NavisColorStyleData.tonalStyleOf(context),
                    tooltip: l10n.eqIncrease,
                    onPressed: () => onNudge(1),
                    icon: const Icon(Icons.add),
                  ),
                ),
              ],
            ),
            if (!dense) ...[
              const SizedBox(height: 8),
              Text(
                l10n.eqNumericPreview,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CancelNumberIntent extends Intent {
  const new();
}

/// The editing mode as a compact "Advanced ▾" button for the top bar. Opens
/// the shared choice sheet; [onChanged] gets a different pick. Its label wraps
/// to two lines, so the slot it is given must fit its widest word plus
/// [chromeWidth] (padding and the arrow).
class EqModeSelector extends StatelessWidget {
  const new({
    required this.mode,
    required this.modes,
    required this.onChanged,
    super.key,
  });

  /// Horizontal padding (8 + 8) and the 20 dp arrow around the label.
  static const double chromeWidth = 36;

  final EqMode mode;
  final List<EqMode> modes;

  /// Null disables the button (a number is being edited).
  final ValueChanged<EqMode>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: l10n.eqMode,
      child: TextButton(
        key: const ValueKey('eq-mode-selector'),
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
          alignment: AlignmentDirectional.centerStart,
          foregroundColor: colors.primary,
        ),
        onPressed: onChanged == null
            ? null
            : () async {
                final picked = await showSettingsChoiceSheet<EqMode>(
                  anchor: context,
                  title: l10n.eqMode,
                  current: mode,
                  choices: [
                    for (final value in modes)
                      SettingsChoice<EqMode>(value, eqModeLabel(l10n, value)),
                  ],
                  keyPrefix: 'eq-mode',
                );
                if (picked != null && picked != mode) onChanged!(picked);
              },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Wraps to a second line rather than shrinking: a scaled-down
            // label is unreadable ("Imported Fixed Bands" fell to 0.48x).
            Flexible(child: Text(eqModeLabel(l10n, mode), maxLines: 2)),
            const Icon(Icons.arrow_drop_down, size: 20),
          ],
        ),
      ),
    );
  }
}

String eqModeLabel(AppLocalizations l10n, EqMode mode) => switch (mode) {
  EqMode.simple => l10n.eqSimple,
  EqMode.tenBand => l10n.eqTenBand,
  EqMode.advanced => l10n.eqAdvanced,
  EqMode.importedFixed => l10n.eqImportedFixed,
};
