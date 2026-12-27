import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/domain/castable_station.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// Playback features a receiver may lack; mirrors [CastCapabilities].
enum CastFeature { seek, volume, crossfade, replayGain, eq, speed }

/// The icon for a receiver row; a Sonos room that leads a group shows the
/// group icon (known devices carry no group, so they get the single speaker).
IconData castDeviceIcon(CastDevice d) => switch (d.kind) {
  CastDeviceKind.upnp => Icons.tv,
  CastDeviceKind.cast => Icons.cast,
  CastDeviceKind.sonos =>
    (d.group?.memberIds.length ?? 0) > 1 ? Icons.speaker_group : Icons.speaker,
};

/// A receiver's protocol: "Google Cast (Beta) · UPnP" (Cast first) for a row merged
/// over both, else its one kind.
String castDeviceKindLabel(AppLocalizations l10n, CastDevice d) {
  String one(CastDeviceKind kind) => switch (kind) {
    CastDeviceKind.upnp => l10n.castDeviceKindUpnp,
    CastDeviceKind.cast => l10n.castDeviceKindCast,
    CastDeviceKind.sonos => l10n.castDeviceKindSonos,
  };
  final alt = d.alt;
  if (alt == null) return one(d.kind);
  final (first, second) = d.kind == CastDeviceKind.cast
      ? (d.kind, alt.kind)
      : (alt.kind, d.kind);
  return '${one(first)} · ${one(second)}';
}

/// Whether [d] can be reached over a protocol that is still in beta.
bool castDeviceIsBeta(CastDevice d) =>
    d.kind != CastDeviceKind.upnp || d.alt != null;

/// The device Navis is casting to (or connecting to), null when the flag is
/// off or playback is local. A casting group reads "Living Room + 1". Surfaces
/// show casting state only while non-null.
final castActiveDeviceNameProvider = Provider<String?>((ref) {
  if (!ref.watch(castingEnabledProvider)) return null;
  final session = ref.watch(castSessionProvider);
  if (session.status == CastStatus.idle) return null;
  final name = session.device?.name;
  // ponytail: "+ N" is not localized; the provider has no BuildContext.
  return name != null && session.members.length > 1
      ? '$name + ${session.members.length - 1}'
      : name;
});

/// True when a cast session is not idle (flag on). Surfaces that only appear
/// while casting watch this.
final castActiveProvider = Provider<bool>((ref) {
  if (!ref.watch(castingEnabledProvider)) return false;
  return ref.watch(
    castSessionProvider.select((s) => s.status != CastStatus.idle),
  );
});

/// True when the playing radio station cannot be cast: not relayable, or iOS
/// (always direct mode, which never relays stations). False for songs and
/// while a session is active, so the cast controls stay reachable.
final castRadioBlockedProvider = Provider<bool>((ref) {
  final station = ref.watch(playerStateProvider.select((p) => p.radioStation));
  if (station == null || ref.watch(castActiveProvider)) return false;
  return defaultTargetPlatform == TargetPlatform.iOS ||
      !isCastableStation(
        InternetRadioStation(
          id: station.stationId,
          name: station.stationName,
          streamUrl: station.streamUrl,
        ),
      );
});

/// Whether `feature` is unavailable on the active receiver. False when the
/// flag is off or playback is local, so existing layouts never change.
final castFeatureUnavailableProvider = Provider.family<bool, CastFeature>((
  ref,
  feature,
) {
  if (!ref.watch(castActiveProvider)) return false;
  final caps = ref.watch(castSessionProvider.select((s) => s.capabilities));
  return !switch (feature) {
    CastFeature.seek => caps.seek,
    CastFeature.volume => caps.volume,
    CastFeature.crossfade => caps.crossfade,
    CastFeature.replayGain => caps.replayGain,
    CastFeature.eq => caps.eq,
    CastFeature.speed => caps.speed,
  };
});

/// True while EQ, speed and ReplayGain changes reach the receiver through
/// Navis rendering: the current track is rendered, or the session can render
/// and the change applies from the next track.
final castRenderedProvider = Provider<bool>(
  (ref) =>
      ref.watch(castActiveProvider) &&
      ref.watch(
        castSessionProvider.select(
          (s) => s.capabilities.rendered || s.capabilities.renderable,
        ),
      ),
);

/// True while rendered audio can be restarted now with the new processing.
final castApplyNowProvider = Provider<bool>(
  (ref) =>
      ref.watch(castActiveProvider) &&
      ref.watch(castSessionProvider.select((s) => s.capabilities.applyNow)),
);

/// Spinner for a pending cast state; a still icon under reduced motion. Always
/// carries [semanticsLabel].
class CastBusyIndicator extends StatelessWidget {
  const new({required this.semanticsLabel, this.size = 20, super.key});

  final String semanticsLabel;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: MotionPolicy.of(context).reduceMotion
        ? Icon(Icons.more_horiz, size: size, semanticLabel: semanticsLabel)
        : CircularProgressIndicator(
            strokeWidth: 2,
            semanticsLabel: semanticsLabel,
          ),
  );
}
