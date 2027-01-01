import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/presentation/desktop_volume_slider.dart';

/// Receiver volume before a mute, restored by the next unmute. One value for
/// every volume control, never louder than the receiver was since; it resets
/// when casting stops or the device changes, not when the same device
/// reconnects.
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
    // Not `ref.listen`: Riverpod pauses it while no widget watches this.
    final sub = ref.watch(castControllerProvider).sessionChanges.listen((s) {
      if (s.volume > 0.001 && s.volume < (state ?? 0)) state = s.volume;
    });
    ref.onDispose(() => unawaited(sub.cancel()));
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
    this.memberId,
  });

  final double volume;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final VoidCallback onMuteToggle;
  final Widget Function(BuildContext context, CastVolumeView view) builder;

  /// A Sonos group member: the control then shows and sets that room's volume
  /// (`setMemberVolume`) instead of the group's, and is
  /// disabled when the room has a fixed volume.
  final String? memberId;

  @override
  ConsumerState<CastVolumeBuilder> createState() => _CastVolumeBuilderState();
}

CastGroupMember? _memberOf(CastSessionState s, String? id) =>
    s.members.where((m) => m.deviceId == id).firstOrNull;

class _CastVolumeBuilderState extends ConsumerState<CastVolumeBuilder> {
  /// How long a value set by the user outranks the receiver's reported one.
  // ponytail: a member's volume only arrives with the ~5 s topology poll, so
  // its hold must outlast one poll; S5b retunes this when members get events.
  Duration get _holdFor => Duration(seconds: widget.memberId == null ? 2 : 6);

  double? _pending;
  Timer? _timer;

  /// The thumb is being dragged: the receiver's reports must not move it.
  bool _dragging = false;

  /// Whose volume the controls show: casting or not, and on which device.
  (bool, String?)? _owner;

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
    final id = widget.memberId;
    final controller = ref.read(castControllerProvider);
    if (id == null) {
      _hold(volume, expires: true);
      unawaited(controller.setVolume(volume));
    } else if (_memberOf(ref.read(castSessionProvider), id) != null) {
      // A room that has left the group takes no volume.
      _hold(volume, expires: true);
      unawaited(controller.setMemberVolume(id, volume));
    }
  }

  @override
  void didUpdateWidget(CastVolumeBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.memberId != widget.memberId) {
      _timer?.cancel();
      _timer = null;
      _pending = null;
      _dragging = false;
    }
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
    // A new owner of the volume (this computer, or another device) gets new
    // controls and no held value: a drag held across the change must not reach
    // it.
    final owner = (
      active,
      ref.watch(castSessionProvider.select((s) => s.device?.id)),
    );
    if (owner != _owner) {
      _owner = owner;
      _timer?.cancel();
      _timer = null;
      _pending = null;
      _dragging = false;
    }
    return KeyedSubtree(
      key: ValueKey<(bool, String?)>(owner),
      child: _controls(context, active),
    );
  }

  Widget _controls(BuildContext context, bool active) {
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
    final id = widget.memberId;
    ref.listen(
      castSessionProvider.select(
        (s) => id == null ? s.volume : _memberOf(s, id)?.volume,
      ),
      (_, _) {
        if (!_dragging) _release();
      },
    );
    final session = ref.watch(castSessionProvider);
    final member = _memberOf(session, id);
    final supported = id == null
        ? !ref.watch(castFeatureUnavailableProvider(CastFeature.volume))
        : !(member?.fixedVolume ?? true);
    // A control that just lost its volume reports no end of the drag.
    if (!supported) {
      _timer?.cancel();
      _timer = null;
      _pending = null;
      _dragging = false;
    }
    final shown =
        _pending ?? (id == null ? session.volume : member?.volume ?? 0);
    return widget.builder(
      context,
      CastVolumeView(
        volume: shown,
        enabled: supported,
        disabledReason: supported
            ? null
            : AppLocalizations.of(context)!.castVolumeSetOnDevice(
                id == null ? session.device?.name ?? '' : member?.name ?? '',
              ),
        // The receiver is set once the drag ends; the thumb is tracked here
        // meanwhile.
        onChanged: _hold,
        onChangeEnd: _send,
        onMuteToggle: () {
          final restore = ref.read(castRestoreVolumeProvider.notifier);
          if (shown <= 0.001) {
            // Without a level to restore: one step, never a guessed level.
            _send(
              ref.read(castRestoreVolumeProvider) ?? session.volumeStep / 100,
            );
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
