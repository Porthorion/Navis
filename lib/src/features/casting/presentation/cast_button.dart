import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider;

/// Wraps the cast icon in a surface's own button chrome.
typedef CastButtonBuilder = Widget Function(
  BuildContext context, {
  required String tooltip,
  required Widget icon,
  required VoidCallback? onPressed,
});

/// Cast entry point: idle icon, a spinner while connecting, a tinted
/// "connected" icon while casting. Renders nothing unless casting is enabled.
/// Tapping opens the device picker anchored to this button. While a radio
/// station plays and nothing is cast, it is disabled (radio cannot be cast).
class CastButton extends ConsumerWidget {
  const new({this.builder, this.onlyWhileActive = false, super.key});

  /// Renders nothing while idle, for surfaces (the phone mini bar) that show
  /// the button only once a session exists.
  final bool onlyWhileActive;

  /// Surface-specific button; defaults to a plain [IconButton].
  final CastButtonBuilder? builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(castingEnabledProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final primary = Theme.of(context).colorScheme.primary;
    final session = ref.watch(castSessionProvider);
    if (onlyWhileActive && session.status == CastStatus.idle) {
      return const SizedBox.shrink();
    }
    final radio = ref.watch(playerStateProvider.select((p) => p.isRadioMode));
    final blocked = radio && session.status == CastStatus.idle;
    final device = session.device?.name ?? '';
    final (tooltip, icon) = switch (session.status) {
      CastStatus.idle => (
        blocked ? l10n.castRadioUnavailable : l10n.castButtonTooltip,
        const Icon(Icons.cast),
      ),
      CastStatus.casting => (
        l10n.castCastingTo(device),
        Icon(Icons.cast_connected, color: primary),
      ),
      CastStatus.connecting ||
      CastStatus.reconnecting ||
      CastStatus.handingBack => (
        l10n.castConnectingTo(device),
        SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            semanticsLabel: l10n.castConnectingTo(device),
          ),
        ),
      ),
    };
    final onPressed = blocked
        ? null
        : () => unawaited(showCastDevicePicker(context, ref));
    return Semantics(
      container: true,
      button: true,
      label: tooltip,
      onTap: onPressed,
      enabled: !blocked,
      excludeSemantics: true,
      // Announce only once casting has started, never while idle (a failed
      // connect returns to idle) or while connecting.
      liveRegion: session.status == CastStatus.casting,
      child:
          builder?.call(
            context,
            tooltip: tooltip,
            icon: icon,
            onPressed: onPressed,
          ) ??
          IconButton(tooltip: tooltip, onPressed: onPressed, icon: icon),
    );
  }
}
