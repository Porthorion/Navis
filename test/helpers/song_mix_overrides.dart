import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

import 'profile_keys.dart';

class MockSongMixApi extends Mock with ProfileKeys implements SubsonicApiClient;

class _SpySameVibes extends SameVibesNotifier {
  new(this.log);

  final List<String> log;

  @override
  SameVibesState build() => const SameVibesState.inactive();

  @override
  Future<void> activate(String seedSongId, {bool automatic = false}) async {
    log.add('sameVibes:$seedSongId:$automatic');
  }
}

/// For a search surface: online, [songId] playing once it was tapped, and Same
/// Vibes recording its starts into [log]. The test supplies the server client
/// ([MockSongMixApi]) and a queue that bumps the replacement epoch.
List<Override> songMixOverrides(List<String> log, String songId) => <Override>[
  audioHandlerProvider.overrideWithValue(null),
  playerStateProvider.overrideWithValue(
    const PlaybackSnapshot.idle().copyWith(currentSongId: songId),
  ),
  searchIsOfflineProvider.overrideWithValue(false),
  sameVibesProvider.overrideWith(() => _SpySameVibes(log)),
];
