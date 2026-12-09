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
/// [labelled] draws the word "Shuffle" beside the icon (the phone bottom bar);
/// the state, haptic and key are the same either way.
class QueueShuffleToggle extends ConsumerWidget {
  const new({this.labelled = false, super.key});

  final bool labelled;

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
