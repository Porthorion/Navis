import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

/// Playback features a receiver may lack; mirrors [CastCapabilities].
enum CastFeature { seek, volume, crossfade, replayGain, eq, speed }

/// The device Navis is casting to (or connecting to), null when the flag is
/// off or playback is local. Surfaces show casting state only while non-null.
final castActiveDeviceNameProvider = Provider<String?>((ref) {
  if (!ref.watch(castingEnabledProvider)) return null;
  final session = ref.watch(castSessionProvider);
  return session.status == CastStatus.idle ? null : session.device?.name;
});

/// True when a cast session is not idle (flag on). Surfaces that only appear
/// while casting watch this.
final castActiveProvider = Provider<bool>((ref) {
  if (!ref.watch(castingEnabledProvider)) return false;
  return ref.watch(
    castSessionProvider.select((s) => s.status != CastStatus.idle),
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
