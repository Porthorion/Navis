import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';

/// Output settings, inline on the Equalizer page (which scrolls it): automatic
/// headroom, the gain breakdown, application reason, legacy reset and
/// recovery notices, Reset to Flat and the preset source (collapsed).
class EqOutputSection extends ConsumerWidget {
  const new({this.editing = false, super.key});

  /// An inline editing session is open: Reset to Flat and Automatic Headroom
  /// wait, so the session's snapshot and Undo stay coherent.
  final bool editing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(equalizerProvider).asData?.value;
    if (value == null) return const Center(child: CircularProgressIndicator());
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(equalizerProvider.notifier);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final attenuation = value.application?.headroomDb ?? 0;
    final preamp = value.configuration.preampDb;
    Widget row(String label, double db, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: strong
                  ? theme.textTheme.titleSmall
                  : theme.textTheme.bodyMedium,
            ),
          ),
          Text(
            '${eqSignedGain(db)} dB',
            style:
                (strong
                        ? theme.textTheme.titleSmall
                        : theme.textTheme.bodyMedium)
                    ?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSearchTarget(
          item: SettingsSearchItem.eqAutoHeadroom,
          child: NavisSwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.eqAutoHeadroom),
            subtitle: Text(l10n.eqAutoHeadroomDescription),
            value: value.configuration.autoHeadroom,
            onChanged: editing
                ? null
                : (enabled) => unawaited(
                    controller.setConfiguration(
                      value.configuration.copyWith(autoHeadroom: enabled),
                    ),
                  ),
          ),
        ),
        if (!value.configuration.autoHeadroom)
          Text(
            l10n.eqClippingRisk,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.error),
          ),
        const SizedBox(height: 12),
        Card.outlined(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row(l10n.eqAuthoredPreamp, preamp),
                row(l10n.eqAttenuation, attenuation),
                const Divider(),
                row(l10n.eqEffectiveOutput, preamp + attenuation, strong: true),
                const SizedBox(height: 4),
                Text(
                  l10n.eqOutputExplanation,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (value.application?.reason != null) ...[
          const SizedBox(height: 12),
          Text(value.application!.reason!),
        ],
        if (value.legacyResetNotice)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.eqLegacyReset),
            trailing: TextButton(
              onPressed: () => unawaited(controller.acknowledgeLegacyReset()),
              child: Text(l10n.eqDismiss),
            ),
          ),
        if (value.recoveryMessage != null) Text(value.recoveryMessage!),
        const SizedBox(height: 12),
        SettingsSearchTarget(
          item: SettingsSearchItem.eqResetFlat,
          child: OutlinedButton.icon(
            onPressed: editing
                ? null
                : () => unawaited(
                    controller.setConfiguration(
                      EqConfiguration.flat(
                        mode: value.configuration.mode == EqMode.importedFixed
                            ? EqMode.advanced
                            : value.configuration.mode,
                      ).copyWith(enabled: value.configuration.enabled),
                    ),
                  ),
            icon: const Icon(Icons.restart_alt),
            label: Text(l10n.eqReset),
          ),
        ),
        if (value.origin?.source != null)
          ExpansionTile(
            // Collapsed: where the preset came from is rarely needed.
            key: const ValueKey('eq-source'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text(l10n.eqSource, style: theme.textTheme.titleMedium),
            children: [
              SelectableText(
                value.origin!.source!.measurementSource ?? 'AutoEQ',
              ),
              if (value.origin!.source!.target != null)
                SelectableText(
                  '${l10n.eqTarget}: ${value.origin!.source!.target!}',
                ),
              if (value.origin!.source!.revision != null)
                SelectableText(value.origin!.source!.revision!),
              if (value.origin!.source!.url != null)
                SelectableText(value.origin!.source!.url!),
              const SizedBox(height: 4),
              Text(
                l10n.eqOriginalSource,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
      ],
    );
  }
}
