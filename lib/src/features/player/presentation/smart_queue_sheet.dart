import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/server_mix_seed_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

Future<PreferredMixMode> _readPreferredMixMode(WidgetRef ref) async {
  return await _resolvePreferredMixMode(
    read: ref.read,
    loadSettings: () => ref.read(settingsRepositoryProvider).getSettings(),
  );
}

Future<PreferredMixMode> _readPreferredMixModeFromContainer(
  ProviderContainer container,
) async {
  return await _resolvePreferredMixMode(
    read: container.read,
    loadSettings: () =>
        container.read(settingsRepositoryProvider).getSettings(),
  );
}

Future<PreferredMixMode> _resolvePreferredMixMode({
  required T Function<T>(ProviderListenable<T>) read,
  required Future<AppSettingsModel> Function() loadSettings,
}) async {
  // Settings are read from storage rather than the policy provider, which
  // denies everything until the settings stream has emitted.
  final settings = await loadSettings();
  return preferredMixModeFromSettings(
    settings,
    lastFmVerified: lastFmVerifiedFromSettings(read, settings),
  );
}

Future<void> activatePreferredMixMode(
  WidgetRef ref, {
  required String seedSongId,
}) async {
  final mode = await _readPreferredMixMode(ref);
  return await _activatePreferredMixMode(
    mode: mode,
    instantMix: ref.read(instantMixProvider.notifier),
    sameVibes: ref.read(sameVibesProvider.notifier),
    seedSongId: seedSongId,
  );
}

/// [automatic] is a start the user did not ask for by name: it fails quietly,
/// and Server Mix is skipped where its button would be unavailable. [onlyIf]
/// is asked after the last await, so a newer choice is never overridden.
Future<void> activatePreferredMixModeFromContainer(
  ProviderContainer container, {
  required String seedSongId,
  bool automatic = false,
  bool Function()? onlyIf,
}) async {
  final mode = await _readPreferredMixModeFromContainer(container);
  if (automatic &&
      mode == PreferredMixMode.legacyInstantMix &&
      !await readServerMixSeedAvailable(container, seedSongId)) {
    return;
  }
  if (onlyIf != null && !onlyIf()) return;
  return await _activatePreferredMixMode(
    mode: mode,
    instantMix: container.read(instantMixProvider.notifier),
    sameVibes: container.read(sameVibesProvider.notifier),
    seedSongId: seedSongId,
    automatic: automatic,
  );
}

Future<void> togglePreferredMixMode(
  WidgetRef ref, {
  required String seedSongId,
}) async {
  final mode = await _readPreferredMixMode(ref);
  return await _togglePreferredMixMode(
    mode: mode,
    instantMixState: ref.read(instantMixProvider),
    sameVibesState: ref.read(sameVibesProvider),
    instantMix: ref.read(instantMixProvider.notifier),
    sameVibes: ref.read(sameVibesProvider.notifier),
    seedSongId: seedSongId,
  );
}

Future<void> togglePreferredMixModeFromContainer(
  ProviderContainer container, {
  required String seedSongId,
}) async {
  final mode = await _readPreferredMixModeFromContainer(container);
  return await _togglePreferredMixMode(
    mode: mode,
    instantMixState: container.read(instantMixProvider),
    sameVibesState: container.read(sameVibesProvider),
    instantMix: container.read(instantMixProvider.notifier),
    sameVibes: container.read(sameVibesProvider.notifier),
    seedSongId: seedSongId,
  );
}

Future<void> _activatePreferredMixMode({
  required PreferredMixMode mode,
  required InstantMixNotifier instantMix,
  required SameVibesNotifier sameVibes,
  required String seedSongId,
  bool automatic = false,
}) async {
  if (mode == PreferredMixMode.legacyInstantMix) {
    sameVibes.deactivate();
    await instantMix.activate(seedSongId, automatic: automatic);
  } else {
    instantMix.deactivate();
    await sameVibes.activate(seedSongId, automatic: automatic);
  }
}

Future<void> _togglePreferredMixMode({
  required PreferredMixMode mode,
  required InstantMixState instantMixState,
  required SameVibesState sameVibesState,
  required InstantMixNotifier instantMix,
  required SameVibesNotifier sameVibes,
  required String seedSongId,
}) async {
  if (mode == PreferredMixMode.legacyInstantMix) {
    sameVibes.deactivate();
    if (instantMixState.active) {
      instantMix.deactivate();
      return;
    }
    await instantMix.activate(seedSongId);
    return;
  }

  instantMix.deactivate();
  if (sameVibesState.active) {
    sameVibes.stopByHand();
    return;
  }
  await sameVibes.activate(seedSongId);
}
