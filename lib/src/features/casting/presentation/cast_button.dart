import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';

/// Wraps the cast icon in a surface's own button chrome.
typedef CastButtonBuilder = Widget Function(
  BuildContext context, {
  required String tooltip,
  required Widget icon,
  required VoidCallback? onPressed,
});

/// Cast entry point: idle icon, a spinner while connecting, a glowing accent
/// "connected" icon while casting (never a device name: the tooltip and
/// semantics carry it). Renders nothing unless casting is enabled.
/// Tapping opens the device picker anchored to this button. While a radio
/// station plays and nothing is cast, it is disabled (radio cannot be cast).
class CastButton extends ConsumerStatefulWidget {
  const new({
    this.builder,
    this.onlyWhileActive = false,
    this.showState = true,
    this.onArt = false,
    super.key,
  });

  /// Renders nothing while idle, for surfaces (the phone mini bar) that show
  /// the button only once a session exists.
  final bool onlyWhileActive;

  /// False for surfaces that must not reveal a session (the mini player): the
  /// plain idle icon in every state; the tooltip and picker still follow the
  /// session.
  final bool showState;

  /// Over the Cover First art: a white glyph (the casting glow keeps the
  /// accent).
  final bool onArt;

  /// Surface-specific button; defaults to a plain [IconButton].
  final CastButtonBuilder? builder;

  @override
  ConsumerState<CastButton> createState() => _CastButtonState();
}

class _CastButtonState extends ConsumerState<CastButton> {
  /// Casting was seen since the last idle; its end is announced once.
  late bool _sawCasting;
  bool _announceEnd = false;

  @override
  void initState() {
    super.initState();
    _sawCasting = ref.read(castSessionProvider).status == CastStatus.casting;
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(castingEnabledProvider)) return const SizedBox.shrink();
    ref.listen(castSessionProvider.select((s) => s.status), (_, status) {
      if (status == CastStatus.casting) {
        _sawCasting = true;
      } else if (status == CastStatus.idle) {
        setState(() => _announceEnd = _sawCasting);
        _sawCasting = false;
      } else if (_announceEnd) {
        setState(() => _announceEnd = false);
      }
    });
    final l10n = AppLocalizations.of(context)!;
    final primary = Theme.of(context).colorScheme.primary;
    final session = ref.watch(castSessionProvider);
    if (widget.onlyWhileActive && session.status == CastStatus.idle) {
      return const SizedBox.shrink();
    }
    final blocked = ref.watch(castRadioBlockedProvider);
    final device =
        ref.watch(castActiveDeviceNameProvider) ?? session.device?.name ?? '';
    final connecting = session.device == null
        ? l10n.loginConnecting
        : l10n.castConnectingTo(device);
    final (tooltip, state) = switch (session.status) {
      CastStatus.idle => (
        blocked ? l10n.castRadioUnavailable : l10n.castButtonTooltip,
        const Icon(Icons.cast),
      ),
      CastStatus.casting => (
        l10n.castCastingTo(device),
        Icon(
          Icons.cast_connected,
          key: const ValueKey<String>('castGlowIcon'),
          color: widget.onArt ? Colors.white : primary,
          // The soft accent halo; shadows follow the glyph's alpha.
          shadows: <Shadow>[
            Shadow(color: primary.withValues(alpha: 0.9), blurRadius: 12),
            Shadow(color: primary.withValues(alpha: 0.6), blurRadius: 24),
          ],
        ),
      ),
      CastStatus.connecting ||
      CastStatus.reconnecting ||
      CastStatus.handingBack => (
        connecting,
        CastBusyIndicator(semanticsLabel: connecting),
      ),
    };
    final casting = session.status == CastStatus.casting;
    final plain = widget.showState ? state : const Icon(Icons.cast);
    final icon = widget.onArt && !(casting)
        ? ColorFiltered(
            colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
            child: plain,
          )
        : plain;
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
      // Announce only when casting starts or ends, never for a failed connect
      // or while connecting, reconnecting or handing back.
      liveRegion: casting || _announceEnd,
      child:
          widget.builder?.call(
            context,
            tooltip: tooltip,
            icon: icon,
            onPressed: onPressed,
          ) ??
          IconButton(tooltip: tooltip, onPressed: onPressed, icon: icon),
    );
  }
}
