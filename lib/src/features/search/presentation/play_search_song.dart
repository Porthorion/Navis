import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/recommendation_session_coordinator.dart';
import 'package:navis/src/features/player/presentation/smart_queue_sheet.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

/// A tap on a song in Search: plays it at once and, unless switched off, lets
/// similar songs follow it.
///
/// Takes the container because the overlay or page that was tapped may be
/// gone before the song has loaded.
Future<void> playSearchSong(ProviderContainer container, Song song) async {
  final epoch = container.read(regularQueueReplacementEpochProvider);
  final sessions = container.read(recommendationSessionProvider.notifier);
  final starts = sessions.starts;
  // Play first; the mix starts only after the replace, which would end it.
  await container.read(queueProvider.notifier).replaceWithSongs(<Song>[song]);

  // This tap's queue is still the queue (one replacement since it, the same
  // song current, no station) and no mix or radio was started since, even one
  // switched off again or still looking up.
  bool stillWanted() {
    final PlaybackSnapshot playing =
        container.read(audioHandlerProvider)?.snapshot ??
        container.read(playerStateProvider);
    return container.read(regularQueueReplacementEpochProvider) == epoch + 1 &&
        sessions.starts == starts &&
        playing.currentSongId == song.id &&
        !playing.isRadioMode;
  }

  if (!stillWanted()) return;
  final settings = await container
      .read(settingsRepositoryProvider)
      .getSettings();
  if (!sameVibesFromSearchEnabled(settings.disabledIntegrations) ||
      container.read(sourceForProvider)(song.id) == null ||
      container.read(searchIsOfflineProvider)) {
    return;
  }
  await activatePreferredMixModeFromContainer(
    container,
    seedSongId: song.id,
    automatic: true,
    onlyIf: stillWanted,
  );
}
