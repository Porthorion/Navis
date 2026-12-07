import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/routing/navigation_service.dart';

/// The "Cast Devices" list of Playback settings: every remembered device, to
/// open its settings or forget it. Nothing (no header either) while casting is
/// off, the list is empty or still loading.
class CastKnownDevicesSection extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(castingEnabledProvider)
        ? ref.watch(castKnownDevicesProvider).value
        : null;
    if (devices == null || devices.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NavisSectionHeader(
          title: AppLocalizations.of(context)!.castKnownDevicesSectionTitle,
          compact: true,
          maxLines: null,
          padding: const EdgeInsetsDirectional.only(top: 24, bottom: 8),
        ),
        for (final device in devices)
          _KnownDeviceRow(
            key: ValueKey<String>('castKnownDevice-${device.id}'),
            device: device,
          ),
      ],
    );
  }
}

class _KnownDeviceRow extends ConsumerWidget {
  const new({super.key, required this.device});

  final CastDevice device;

  Future<void> _forget(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    // Read before the dialog: the row may unmount while it is open (the list
    // changed), and a confirmed forget must still run.
    final store = ref.read(castDeviceSettingsStoreProvider);
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.castForgetDeviceTitle,
      message: l10n.castForgetDeviceMessage(device.name),
      confirmLabel: l10n.castForgetDeviceConfirm,
      destructive: true,
    );
    if (confirmed) await store.forget(device.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(castDeviceIcon(device)),
      title: Text(device.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: device.manual ? Text(l10n.castDeviceAddedManually) : null,
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: l10n.castForgetDeviceTooltip(device.name),
        onPressed: () => unawaited(_forget(context, ref)),
      ),
      onTap: () => NavService.openCastDeviceSettings(context, ref, device.id),
    );
  }
}
