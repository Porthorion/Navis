import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/presentation/desktop_volume_slider.dart';

/// Receiver volume before a mute, restored by the next unmute. One value for
/// every volume control; it resets when casting stops or the device changes,
/// not when the same device reconnects.
class CastRestoreVolume extends Notifier<double?> {
  @override
  double? build() {
    ref.watch(
      castSessionProvider.select(
        // A reconnect to the same device keeps the level; stopping or another
        // device resets it.
        (s) => s.status == CastStatus.idle ? null : s.device?.id,
      ),
    );
    return null;
  }

  void remember(double volume) => state = volume;
}

final castRestoreVolumeProvider = NotifierProvider<CastRestoreVolume, double?>(
  CastRestoreVolume.new,
);

/// What a volume control shows and calls right now: the local player's, or the
/// cast receiver's while casting.
class CastVolumeView {
  const new({
    required this.volume,
    required this.enabled,
    required this.disabledReason,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onMuteToggle,
  });

  final double volume;
  final bool enabled;

  /// "Volume is set on {device}" when the receiver has no volume control,
  /// "Connecting to {device}" while the session is not ready; null when the
  /// control is usable.
  final String? disabledReason;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final VoidCallback onMuteToggle;
}

/// Hands [builder] the local volume callbacks untouched while playback is
/// local (or the flag is off). While casting it shows the receiver's volume,
/// sends changes through the cast controller (never the local player) and
/// holds a just-set value until the receiver answers, so a control does not
/// snap back after a drag or mute. While connecting it shows the local volume,
/// disabled.
class CastVolumeBuilder extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.volume,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onMuteToggle,
    required this.builder,
  });

  final double volume;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final VoidCallback onMuteToggle;
  final Widget Function(BuildContext context, CastVolumeView view) builder;

  @override
  ConsumerState<CastVolumeBuilder> createState() => _CastVolumeBuilderState();
}

class _CastVolumeBuilderState extends ConsumerState<CastVolumeBuilder> {
  /// How long a value set by the user outranks the receiver's reported one.
  static const _holdFor = Duration(seconds: 2);

  double? _pending;
  Timer? _timer;

  /// The thumb is being dragged: the receiver's reports must not move it.
  bool _dragging = false;

  void _hold(double volume, {bool expires = false}) {
    _timer?.cancel();
    _timer = expires ? Timer(_holdFor, _release) : null;
    _dragging = !expires;
    setState(() => _pending = volume);
  }

  void _release() {
    _timer?.cancel();
    _timer = null;
    if (mounted && _pending != null) setState(() => _pending = null);
  }

  void _send(double volume) {
    _hold(volume, expires: true);
    unawaited(ref.read(castControllerProvider).setVolume(volume));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _connecting(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final name = ref.watch(castActiveDeviceNameProvider);
    return name == null ? l10n.loginConnecting : l10n.castConnectingTo(name);
  }

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(castActiveProvider);
    final casting =
        active &&
        ref.watch(
          castSessionProvider.select((s) => s.status == CastStatus.casting),
        );
    if (!casting) {
      _timer?.cancel();
      _timer = null;
      _pending = null;
      _dragging = false;
      return widget.builder(
        context,
        active
            ? CastVolumeView(
                volume: widget.volume,
                enabled: false,
                disabledReason: _connecting(context),
                onChanged: (_) {},
                onChangeEnd: (_) {},
                onMuteToggle: () {},
              )
            : CastVolumeView(
                volume: widget.volume,
                enabled: true,
                disabledReason: null,
                onChanged: widget.onChanged,
                onChangeEnd: widget.onChangeEnd,
                onMuteToggle: widget.onMuteToggle,
              ),
      );
    }
    ref.listen(castSessionProvider.select((s) => s.volume), (_, _) {
      if (!_dragging) _release();
    });
    final session = ref.watch(castSessionProvider);
    final supported = !ref.watch(
      castFeatureUnavailableProvider(CastFeature.volume),
    );
    final shown = _pending ?? session.volume;
    return widget.builder(
      context,
      CastVolumeView(
        volume: shown,
        enabled: supported,
        disabledReason: supported
            ? null
            : AppLocalizations.of(context)!
                  .castVolumeSetOnDevice(session.device?.name ?? ''),
        // The receiver is set once the drag ends; the thumb is tracked here
        // meanwhile.
        onChanged: _hold,
        onChangeEnd: _send,
        onMuteToggle: () {
          final restore = ref.read(castRestoreVolumeProvider.notifier);
          if (shown <= 0.001) {
            _send(ref.read(castRestoreVolumeProvider) ?? 0.5);
          } else {
            restore.remember(shown);
            _send(0);
          }
        },
      ),
    );
  }
}

/// [DesktopVolumeSlider] that drives the cast receiver while casting; see
/// [CastVolumeBuilder]. Idle (or flag off) it behaves exactly like the plain
/// slider.
class CastAwareVolumeSlider extends StatelessWidget {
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
  Widget build(BuildContext context) => CastVolumeBuilder(
    volume: volume,
    onChanged: onChanged,
    onChangeEnd: onChangeEnd,
    onMuteToggle: onMuteToggle,
    builder: (context, view) => DesktopVolumeSlider(
      volume: view.volume,
      onChanged: view.onChanged,
      onChangeEnd: view.onChangeEnd,
      onMuteToggle: view.onMuteToggle,
      semanticLabel: semanticLabel,
      muteTooltip: muteTooltip,
      unmuteTooltip: unmuteTooltip,
      compact: compact,
      expanded: expanded,
      dense: dense,
      enabled: view.enabled,
      disabledTooltip: view.disabledReason,
    ),
  );
}
