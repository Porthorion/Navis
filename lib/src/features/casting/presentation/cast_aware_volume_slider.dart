import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/presentation/desktop_volume_slider.dart';

/// [DesktopVolumeSlider] that drives the cast receiver while casting.
///
/// Idle (or flag off) it forwards the local callbacks untouched. While casting
/// it shows the receiver's volume, sends changes through the cast controller
/// (never the local player) and is disabled with "Volume is set on {device}"
/// when the receiver has no volume control.
class CastAwareVolumeSlider extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.volume,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onMuteToggle,
    required this.semanticLabel,
    required this.muteTooltip,
    required this.unmuteTooltip,
    this.compact = false,
    this.expanded = false,
    this.dense = false,
  });

  final double volume;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final VoidCallback onMuteToggle;
  final String semanticLabel;
  final String muteTooltip;
  final String unmuteTooltip;
  final bool compact;
  final bool expanded;
  final bool dense;

  @override
  ConsumerState<CastAwareVolumeSlider> createState() =>
      _CastAwareVolumeSliderState();
}

class _CastAwareVolumeSliderState extends ConsumerState<CastAwareVolumeSlider> {
  /// Receiver volume before a mute, restored by the next mute toggle.
  double? _volumeBeforeMute;

  @override
  Widget build(BuildContext context) {
    final casting = ref.watch(castActiveProvider);
    if (!casting) {
      return DesktopVolumeSlider(
        volume: widget.volume,
        onChanged: widget.onChanged,
        onChangeEnd: widget.onChangeEnd,
        onMuteToggle: widget.onMuteToggle,
        semanticLabel: widget.semanticLabel,
        muteTooltip: widget.muteTooltip,
        unmuteTooltip: widget.unmuteTooltip,
        compact: widget.compact,
        expanded: widget.expanded,
        dense: widget.dense,
      );
    }
    final session = ref.watch(castSessionProvider);
    final controller = ref.read(castControllerProvider);
    final supported = !ref.watch(
      castFeatureUnavailableProvider(CastFeature.volume),
    );
    final device = session.device?.name ?? '';
    return DesktopVolumeSlider(
      volume: session.volume,
      // The receiver is set once the drag ends; the slider tracks the thumb
      // itself meanwhile.
      onChanged: (_) {},
      onChangeEnd: (v) => unawaited(controller.setVolume(v)),
      onMuteToggle: () {
        final current = session.volume;
        if (current <= 0.001) {
          unawaited(controller.setVolume(_volumeBeforeMute ?? 0.5));
        } else {
          _volumeBeforeMute = current;
          unawaited(controller.setVolume(0));
        }
      },
      semanticLabel: widget.semanticLabel,
      muteTooltip: widget.muteTooltip,
      unmuteTooltip: widget.unmuteTooltip,
      compact: widget.compact,
      expanded: widget.expanded,
      dense: widget.dense,
      enabled: supported,
      disabledTooltip: AppLocalizations.of(context)!
          .castVolumeSetOnDevice(device),
    );
  }
}
