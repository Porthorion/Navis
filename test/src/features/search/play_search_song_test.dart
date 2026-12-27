import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/recommendation_session_coordinator.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/server_mix_seed_provider.dart';
import 'package:navis/src/features/search/presentation/play_search_song.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../helpers/profile_keys.dart';

class _MockApi extends Mock with ProfileKeys implements SubsonicApiClient;

class _MockSettings extends Mock implements SettingsRepository;

class _Playing extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() => const PlaybackSnapshot.idle();

  void play(String id, {bool radio = false}) =>
      state = const PlaybackSnapshot.idle().copyWith(
        currentSongId: id,
        queueSongIds: <String>[id],
        currentIndex: 0,
        radioStation: radio
            ? const RadioStationMetadata(
                stationId: 's',
                stationName: 'S',
                streamUrl: 'https://radio.example.invalid/live',
              )
            : null,
      );
}

final _playing = NotifierProvider<_Playing, PlaybackSnapshot>(_Playing.new);

/// Replaces like the real queue: it bumps the replacement epoch at once, and a
/// replace overtaken while it loads publishes nothing.
class _Queue extends QueueController {
  new(this.log);

  final List<String> log;
  final gates = <String, Completer<void>>{};
  var _selection = 0;

  @override
  List<String> build() => const <String>[];

  @override
  Future<void> replaceWithSongs(
    List<Song> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    final selection = ++_selection;
    final id = songs.single.id;
    log.add('replace:$id');
    ref.read(regularQueueReplacementEpochProvider.notifier).bump();
    await gates[id]?.future;
    if (selection == _selection) ref.read(_playing.notifier).play(id);
  }
}

class _SameVibes extends SameVibesNotifier {
  new(this.log);

  final List<String> log;

  @override
  SameVibesState build() => const SameVibesState.inactive();

  @override
  Future<void> activate(String seedSongId, {bool automatic = false}) async {
    log.add('sameVibes:$seedSongId:$automatic');
  }

  @override
  void deactivate() {}
}

class _InstantMix extends InstantMixNotifier {
  new(this.log);

  final List<String> log;

  @override
  InstantMixState build() => const InstantMixState.inactive();

  @override
  Future<void> activate(String seedSongId, {bool automatic = false}) async {
    log.add('instantMix:$seedSongId:$automatic');
  }

  @override
  void deactivate() {}
}

const _a = Song(id: 'a', title: 'A');
const _b = Song(id: 'b', title: 'B');

void main() {
  late List<String> log;
  late _Queue queue;
  late _MockSettings settings;
  late AppSettingsModel stored;
  Completer<void>? settingsGate;

  ProviderContainer container({
    SubsonicApiClient? api,
    bool noApi = false,
    bool offline = false,
    bool serverSeed = true,
    SourceFor? sourceFor,
  }) {
    final container = ProviderContainer(
      overrides: [
        if (sourceFor != null) sourceForProvider.overrideWithValue(sourceFor),
        queueProvider.overrideWith(() => queue),
        sameVibesProvider.overrideWith(() => _SameVibes(log)),
        instantMixProvider.overrideWith(() => _InstantMix(log)),
        settingsRepositoryProvider.overrideWithValue(settings),
        audioHandlerProvider.overrideWithValue(null),
        playerStateProvider.overrideWith((ref) => ref.watch(_playing)),
        subsonicApiProvider.overrideWithValue(noApi ? null : api ?? _MockApi()),
        searchIsOfflineProvider.overrideWithValue(offline),
        serverMixSeedAvailableProvider.overrideWith(
          (ref, id) async => serverSeed,
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    log = <String>[];
    queue = _Queue(log);
    stored = AppSettingsModel.defaults();
    settingsGate = null;
    settings = _MockSettings();
    when(settings.getSettings).thenAnswer((_) async {
      await settingsGate?.future;
      return stored;
    });
  });

  test('plays the song, then starts the mix from it', () async {
    await playSearchSong(container(), _a);
    expect(log, ['replace:a', 'sameVibes:a:true']);
  });

  test('switched off, it only plays the song', () async {
    stored = stored.copyWith(
      disabledIntegrations: '["$sameVibesFromSearchOffSettingsKey"]',
    );
    await playSearchSong(container(), _a);
    expect(log, ['replace:a']);
  });

  for (final (name, tap)
      in <(String, Future<void> Function(ProviderContainer))>[
        ('without a server client', (c) => playSearchSong(c, _a)),
        ('offline', (c) => playSearchSong(c, _a)),
      ]) {
    test('$name it only plays the song', () async {
      await tap(
        name == 'offline' ? container(offline: true) : container(noApi: true),
      );
      expect(log, ['replace:a']);
    });
  }

  test('a seed without an owner only plays; an owned one mixes', () async {
    final api = _MockApi();
    final c = container(
      api: api,
      sourceFor: (id) => id == 'b' ? sourceOf(id, api: api) : null,
    );

    await playSearchSong(c, _a);
    await playSearchSong(c, _b);

    expect(log, ['replace:a', 'replace:b', 'sameVibes:b:true']);
  });

  test('a tap during the replace leaves only the later song its mix', () async {
    final c = container();
    queue.gates['a'] = Completer<void>();
    final first = playSearchSong(c, _a);
    await playSearchSong(c, _b);
    queue.gates['a']!.complete();
    await first;
    expect(log, ['replace:a', 'replace:b', 'sameVibes:b:true']);
  });

  test('a tap during the settings read leaves only the later mix', () async {
    final c = container();
    settingsGate = Completer<void>();
    final first = playSearchSong(c, _a);
    await pumpEventQueue();
    final second = playSearchSong(c, _b);
    await pumpEventQueue();
    settingsGate!.complete();
    await Future.wait([first, second]);
    expect(log, ['replace:a', 'replace:b', 'sameVibes:b:true']);
  });

  test('the same song tapped twice starts one mix', () async {
    final c = container();
    queue.gates['a'] = Completer<void>();
    final first = playSearchSong(c, _a);
    final second = playSearchSong(c, _a);
    queue.gates['a']!.complete();
    await Future.wait([first, second]);
    expect(log, ['replace:a', 'replace:a', 'sameVibes:a:true']);
  });

  test('another song or a station by then: no mix', () async {
    for (final radio in [false, true]) {
      log.clear();
      queue = _Queue(log);
      final c = container();
      settingsGate = Completer<void>();
      final tap = playSearchSong(c, _a);
      await pumpEventQueue();
      c.read(_playing.notifier).play(radio ? 'a' : 'other', radio: radio);
      settingsGate!.complete();
      await tap;
      expect(log, ['replace:a'], reason: 'radio: $radio');
    }
  });

  test('Server Mix chosen uses the server mix', () async {
    stored = stored.copyWith(legacyInstantMixEnabled: true);
    await playSearchSong(container(), _a);
    expect(log, ['replace:a', 'instantMix:a:true']);
  });

  test('Server Mix cannot start from a remote-only song', () async {
    stored = stored.copyWith(legacyInstantMixEnabled: true);
    await playSearchSong(container(serverSeed: false), _a);
    expect(log, ['replace:a']);
  });

  test('the same song made current by another replace: no mix', () async {
    final c = container();
    settingsGate = Completer<void>();
    final tap = playSearchSong(c, _a);
    await pumpEventQueue();
    // An album starting with it, for one.
    await c.read(queueProvider.notifier).replaceWithSongs(<Song>[_a]);
    settingsGate!.complete();
    await tap;
    expect(log, ['replace:a', 'replace:a']);
  });

  test('a mix started by hand since the tap: no automatic one', () async {
    final c = container();
    queue.gates['a'] = Completer<void>();
    final tap = playSearchSong(c, _a);
    c
        .read(recommendationSessionProvider.notifier)
        .start(RecommendationMode.personalRadio);
    queue.gates['a']!.complete();
    await tap;
    expect(log, ['replace:a']);
  });
}
