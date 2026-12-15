import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_notices.dart'
    show castServerLabel;
import 'package:navis/src/features/settings/presentation/settings_search.dart'
    show SettingsSearchItem, SettingsSearchTarget;
import 'package:navis/src/providers/app_providers.dart'
    show integrationAccountScopeProvider;
import 'package:navis/src/routing/navigation_service.dart';

/// The "Cast Devices" list of Playback settings: every remembered device, to
/// open its settings or forget it, and "Revoke Cast Keys". Nothing (no header
/// either) while casting is off; the devices wait for the list to load.
class CastKnownDevicesSection extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(castingEnabledProvider)) return const SizedBox.shrink();
    final devices = ref.watch(castKnownDevicesProvider).value ?? const [];
    return SettingsSearchTarget(
      item: SettingsSearchItem.castDevices,
      child: Column(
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
          const _RevokeKeysTile(),
        ],
      ),
    );
  }
}

class _RevokeKeysTile extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_RevokeKeysTile> createState() => _RevokeKeysTileState();
}

class _RevokeKeysTileState extends ConsumerState<_RevokeKeysTile> {
  bool _busy = false;

  String _server(AppLocalizations l10n, AsyncValue<ServerConfigModel?> c) =>
      castServerLabel(c.asData?.value) ?? l10n.castYourServer;

  Future<void> _revoke() async {
    final l10n = AppLocalizations.of(context)!;
    final notices = AppNoticeScope.maybeOf(context);
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.castRevokeKeysConfirmTitle,
      message: l10n.castRevokeKeysConfirmMessage(
        _server(l10n, ref.read(serverConfigStateProvider)),
      ),
      confirmLabel: l10n.castRevokeKeysConfirm,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    // Read after the dialog: the account may have changed while it was open.
    final keys = ref.read(castApiKeyControllerProvider);
    final serverId = ref.read(integrationAccountScopeProvider);
    // A lingering error from an earlier try would swallow this result.
    notices?.dismiss();
    setState(() => _busy = true);
    try {
      // Signed out: no server, so no keys.
      final count = serverId == null ? 0 : await keys.revokeCastKeys(serverId);
      notices?.show(
        message: l10n.castRevokedKeys(count),
        level: AppNoticeLevel.success,
      );
    } on Object {
      notices?.show(
        message: l10n.castRevokeKeysFailed,
        level: AppNoticeLevel.error,
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListTile(
      key: const ValueKey('castRevokeKeys'),
      contentPadding: EdgeInsets.zero,
      enabled: !_busy,
      leading: const Icon(Icons.key_off_outlined),
      title: Text(l10n.castRevokeKeysTitle),
      subtitle: Text(
        l10n.castRevokeKeysSubtitle(
          _server(l10n, ref.watch(serverConfigStateProvider)),
        ),
      ),
      onTap: () => unawaited(_revoke()),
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
      subtitle: Text(
        [
          castDeviceKindLabel(l10n, device),
          if (device.manual) l10n.castDeviceAddedManually,
        ].join(' · '),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: l10n.castForgetDeviceTooltip(device.name),
        onPressed: () => unawaited(_forget(context, ref)),
      ),
      onTap: () => NavService.openCastDeviceSettings(context, ref, device.id),
    );
  }
}
