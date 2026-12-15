import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

/// Whether the current queue plays in shuffled order.
final queueShuffleEnabledProvider = Provider<bool>(
  (ref) => ref.watch(
    playerStateProvider.select(
      (snapshot) => snapshot.shuffleMode == AudioServiceShuffleMode.all,
    ),
  ),
);

/// Turns shuffled queue order on or off.
///
/// Shuffle reorders the queue, so it lives in the queue header rather than
/// the transport; the transport keeps Instant Mix in that slot.
///
/// [labelled] draws the word "Shuffle" beside the icon; [stacked] puts it under
/// the icon, filling its slot (the phone bottom bar's thirds). The state,
/// haptic and key are the same either way.
class QueueShuffleToggle extends ConsumerWidget {
  const new({this.labelled = false, this.stacked = false, super.key});

  final bool labelled;
  final bool stacked;

  static const Key toggleKey = ValueKey<String>('queueShuffleToggle');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final enabled = ref.watch(queueShuffleEnabledProvider);
    final tooltip = enabled
        ? l10n.nowPlayingShuffle
        : l10n.nowPlayingShuffleOff;
    void toggle() {
      NavisHaptics.toggle(HapticCategory.playbackButtons, !enabled);
      unawaited(
        ref
            .read(audioHandlerProvider)
            ?.setShuffleMode(
              enabled
                  ? AudioServiceShuffleMode.none
                  : AudioServiceShuffleMode.all,
            ),
      );
    }

    final primary = Theme.of(context).colorScheme.primary;
    if (stacked) {
      return Semantics(
        toggled: enabled,
        child: QueueBarButton(
          buttonKey: toggleKey,
          icon: enabled ? Icons.shuffle_on_rounded : Icons.shuffle_rounded,
          label: l10n.nowPlayingShuffle,
          tooltip: tooltip,
          color: primary,
          onPressed: toggle,
        ),
      );
    }
    if (labelled) {
      return Tooltip(
        message: tooltip,
        child: Semantics(
          toggled: enabled,
          child: TextButton.icon(
            key: toggleKey,
            icon: Icon(
              enabled ? Icons.shuffle_on_rounded : Icons.shuffle_rounded,
            ),
            label: Text(l10n.nowPlayingShuffle, maxLines: 1),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: enabled ? primary : null,
            ),
            onPressed: toggle,
          ),
        ),
      );
    }
    return IconButton(
      key: toggleKey,
      isSelected: enabled,
      tooltip: tooltip,
      icon: const Icon(Icons.shuffle_rounded),
      selectedIcon: Icon(Icons.shuffle_on_rounded, color: primary),
      onPressed: toggle,
    );
  }
}

/// One slot of the phone queue bar: [icon] above [label] (which wraps at large
/// text), tinted [color] (the primary colour when null).
class QueueBarButton extends StatelessWidget {
  const new({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.color,
    super.key,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton(
        key: buttonKey,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 56),
          shape: const RoundedRectangleBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          foregroundColor: color ?? scheme.primary,
        ),
        onPressed: onPressed,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 24),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              // Capped: at 2.0 the bar would take the list's whole height.
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 1.3),
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ],
        ),
      ),
    );
  }
}

/// Marks a Queue button with a small shuffle badge while shuffle is on, so
/// the state stays visible after Shuffle moved into the queue.
class QueueShuffleBadge extends ConsumerWidget {
  const new({required this.child, super.key});

  static const Key badgeKey = ValueKey<String>('queueShuffleBadge');

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    return Badge(
      key: badgeKey,
      isLabelVisible: ref.watch(queueShuffleEnabledProvider),
      backgroundColor: colors.primary,
      padding: const EdgeInsets.all(1),
      offset: const Offset(6, -6),
      label: Icon(Icons.shuffle_rounded, size: 10, color: colors.onPrimary),
      child: child,
    );
  }
}
