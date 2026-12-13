import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_painter.dart';

/// Output settings: automatic headroom, the gain breakdown, application
/// reason, legacy reset and recovery notices, Reset to Flat and the preset
/// source.
class EqOutputSection extends ConsumerWidget {
  const new({super.key, this.deletedPreset, this.onUndoDelete});

  /// The preset deleted last, offered back through Undo.
  final EqPreset? deletedPreset;

  /// Called once [deletedPreset] was restored, so the owner can forget it.
  final VoidCallback? onUndoDelete;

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
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        Text(l10n.eqOutputSettings, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        NavisSwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.eqAutoHeadroom),
          subtitle: Text(l10n.eqAutoHeadroomDescription),
          value: value.configuration.autoHeadroom,
          onChanged: (enabled) => unawaited(
            controller.setConfiguration(
              value.configuration.copyWith(autoHeadroom: enabled),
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
        if (deletedPreset != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () async {
                if (await controller.restorePreset(deletedPreset!)) {
                  onUndoDelete?.call();
                }
              },
              icon: const Icon(Icons.undo),
              label: Text(l10n.eqUndo),
            ),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: () => unawaited(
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
        if (value.origin?.source != null) ...[
          const Divider(height: 32),
          Text(l10n.eqSource, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SelectableText(value.origin!.source!.measurementSource ?? 'AutoEQ'),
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
        ],
      ],
    );
  }
}
