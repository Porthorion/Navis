import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';
import 'package:navis/src/providers/app_providers.dart'
    show integrationAccountScopeProvider;
import 'package:navis/src/routing/navigation_service.dart';

/// The server's display name for notices and settings: its name, else its host.
String? castServerLabel(ServerConfigModel? config) {
  if (config == null) return null;
  final name = config.name;
  if (name != null && name.isNotEmpty) return name;
  return Uri.tryParse(config.url)?.host ?? config.url;
}

/// Shows the one notice [notice] stands for. These are the only cast
/// events a person ever sees; the shell calls this for each one.
///
/// [lastDeviceId] is the most recent cast device, used when no session is
/// active (a hand back already ended it).
void showCastNotice({
  required BuildContext context,
  required WidgetRef ref,
  required AppNoticeController notices,
  required CastNotice notice,
  String? lastDeviceId,
}) {
  final l10n = AppLocalizations.of(context)!;
  void openDeviceSettings() {
    if (!context.mounted) return;
    final id = ref.read(castSessionProvider).device?.id ?? lastDeviceId;
    if (id == null) {
      unawaited(showCastDevicePicker(context, ref));
    } else {
      NavService.openCastDeviceSettings(context, ref, id);
    }
  }

  switch (notice) {
    case HandedBackAfterFailure(:final deviceName):
      notices.show(
        message: l10n.castNoticeHandedBack(deviceName),
        duration: const Duration(seconds: 6),
      );
    case ApiKeyNeeded(:final serverId):
      final server =
          (serverId == ref.read(integrationAccountScopeProvider)
              ? castServerLabel(
                  ref.read(serverConfigStateProvider).asData?.value,
                )
              : null) ??
          l10n.castServerFallback;
      notices.show(
        message: l10n.castNoticeApiKeyRejected(server),
        level: AppNoticeLevel.error,
        actionLabel: l10n.castNoticeFix,
        onAction: openDeviceSettings,
      );
    case FirstDirectTokenCast():
      notices.show(
        category: AppNoticeCategory.castingTips,
        message: l10n.castNoticeDirectToken,
        duration: const Duration(seconds: 8),
        actionLabel: l10n.navSettings,
        onAction: openDeviceSettings,
      );
    case SonosUpnpDisabled(:final deviceName):
      notices.show(
        message: l10n.castNoticeSonosUpnpDisabled(deviceName),
        duration: const Duration(seconds: 8),
      );
    case SonosDirectTokenRefused(:final deviceName):
      // iOS has no proxy: the connect was abandoned, so point at the setting.
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      notices.show(
        message: ios
            ? l10n.castNoticeSonosTokenIos(deviceName)
            : l10n.castNoticeSonosProxy(deviceName),
        duration: const Duration(seconds: 6),
        actionLabel: ios ? l10n.navSettings : null,
        onAction: ios ? openDeviceSettings : null,
      );
    case DirectTokenRefused(:final deviceName):
      notices.show(
        category: AppNoticeCategory.castingTips,
        message: l10n.castNoticeTokenProxy(deviceName),
        duration: const Duration(seconds: 6),
      );
    case CastKeepAppOpen(:final deviceName):
      // iOS only, when no cast key could be minted or verified: playback
      // stops when Navis closes, which matters more than why it is proxied.
      // DirectTokenRefused is never emitted on iOS.
      notices.show(
        category: AppNoticeCategory.castingTips,
        message: l10n.castNoticeKeepAppOpen(deviceName),
        duration: const Duration(seconds: 8),
      );
    case FirstCastKeyDirect(:final deviceName):
      notices.show(
        category: AppNoticeCategory.castingTips,
        message: l10n.castNoticeFirstCastKey(deviceName),
        duration: const Duration(seconds: 10),
        actionLabel: l10n.navSettings,
        onAction: openDeviceSettings,
      );
  }
}
