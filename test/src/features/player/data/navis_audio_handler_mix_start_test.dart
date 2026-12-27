import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/lastfm_api_client.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/server_mix_seed_provider.dart';
import 'package:navis/src/features/search/presentation/play_search_song.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/profile_keys.dart';
import 'navis_audio_handler_navigation_harness.dart';

class _Api extends Mock with ProfileKeys implements SubsonicApiClient;

class _LastFm extends Mock implements LastFmApiClient;

class _Settings extends Mock implements SettingsRepository;

const _tapped = Song(id: 'song-0', title: 'Song 0');
const _similar = [Song(id: 'song-1', title: 'Song 1', artist: 'Other')];

/// A tap in Search over the real handler, queue and mix notifiers, with the
/// similar-song lookup held until the test answers it.
class _Tap {
  new _(this.sameVibes, this.handler, this.player, this.container);

  static Future<_Tap> create({
    required bool sameVibes,
    IntegrationPolicy policy = const IntegrationPolicy(lastFmVerified: true),
    // Same Vibes asks Last.fm, the mock, unless a test says otherwise.
    Set<String> disabled = const <String>{sameVibesLastFmSettingsKey},
  }) async {
    final directory = await Directory.systemTemp.createTemp('navis-mix-');
    final (handler, player, database) = await createHandler(directory, 6);
    final api = _Api();
    final lastFm = _LastFm();
    final settings = _Settings();
    final requested = <IntegrationService>[];
    final stored = AppSettingsModel.defaults().copyWith(
      legacyInstantMixEnabled: !sameVibes,
      lastFmApiKey: 'key',
      disabledIntegrations: '[${disabled.map((k) => '"$k"').join(',')}]',
    );
    when(settings.getSettings).thenAnswer((_) async => stored);
    final container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWithValue(database),
        audioHandlerProvider.overrideWithValue(handler),
        subsonicApiProvider.overrideWithValue(api),
        settingsRepositoryProvider.overrideWithValue(settings),
        // What the running mix reads its source from.
        appSettingsProvider.overrideWith((ref) => Stream.value(stored)),
        lyricsPrewarmProvider.overrideWithValue((ids, {priorityId}) async {}),
        searchIsOfflineProvider.overrideWithValue(false),
        serverMixSeedAvailableProvider.overrideWith((ref, id) async => true),
        integrationPolicyProvider.overrideWithValue(policy),
        hasLastFmApiKeyProvider.overrideWithValue(true),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        // Recorded, not just failed: the mix swallows what a source throws.
        externalDioFactoryProvider.overrideWithValue((service, {options}) {
          requested.add(service);
          throw StateError('no external request in this test');
        }),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(null),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final tap = _Tap._(sameVibes, handler, player, container)
      ..lastFm = lastFm
      ..requested = requested;
    Future<List<Song>> lookup(Invocation _) {
      if (!tap.asked.isCompleted) tap.asked.complete();
      return tap.answer.future;
    }

    when(
      () => api.getSimilarSongs2(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer(lookup);
    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer(lookup);
    when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
        .thenAnswer(
          (call) async => Song(
            id: call.positionalArguments.first as String,
            title: 'Seed',
            artist: 'Artist',
          ),
        );
    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.success,
        tracks: <LastFmTrackRecommendation>[],
      ),
    );
    void keep<T>(ProviderListenable<T> provider) =>
        container.listen(provider, (_, _) {});
    keep(appSettingsProvider);
    keep(playerStateProvider);
    keep(queueProvider);
    keep(instantMixProvider);
    keep(sameVibesProvider);
    return tap;
  }

  final bool sameVibes;
  final NavisAudioHandler handler;
  final ControllableAudioPlayer player;
  final ProviderContainer container;
  late final _LastFm lastFm;
  late final List<IntegrationService> requested;
  final asked = Completer<void>();
  final answer = Completer<List<Song>>();

  Future<void> start(String id) => sameVibes
      ? container.read(sameVibesProvider.notifier).activate(id)
      : container.read(instantMixProvider.notifier).activate(id);

  void stop() => sameVibes
      ? container.read(sameVibesProvider.notifier).deactivate()
      : container.read(instantMixProvider.notifier).deactivate();

  bool get active => sameVibes
      ? container.read(sameVibesProvider).active
      : container.read(instantMixProvider).active;

  Object? get error => sameVibes
      ? container.read(sameVibesProvider).error
      : container.read(instantMixProvider).error;

  List<String> get queue => handler.snapshot.queueSongIds;

  Future<void> settle() => pumpEventQueue(times: 80);

  /// Taps the song and returns once its similar songs are being looked up.
  Future<({Future<void> done})> tap() async {
    final done = playSearchSong(container, _tapped);
    await asked.future;
    return (done: done);
  }

  /// Taps the song and returns while it still loads.
  Future<(Future<void>, Completer<void>)> tapAndHoldLoad() async {
    final gate = Completer<void>();
    final entered = Completer<void>();
    player
      ..loadGate = gate
      ..loadEntered = entered;
    final done = playSearchSong(container, _tapped);
    await entered.future;
    await settle();
    return (done, gate);
  }
}

/// A mix started from a song just tapped in Search keeps that song where it
/// is: no reload, seek or pause, playing or still buffering (#1035).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  // Why the mix may follow the replace: it does not return while loading.
  test('replacing the queue returns only once the song loaded', () async {
    final directory = await Directory.systemTemp.createTemp('navis-mix-');
    final (handler, player, database) = await createHandler(directory, 3);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final gate = Completer<void>();
    final entered = Completer<void>();
    player
      ..loadGate = gate
      ..loadEntered = entered;
    var replaced = false;
    final replace = handler
        .replaceQueue(['song-0'])
        .then((_) => replaced = true);
    await entered.future;
    await pumpEventQueue(times: 50);
    expect(replaced, isFalse);
    gate.complete();
    await replace;
  });

  for (final loading in [false, true]) {
    test('the first similar songs arrive while it '
        '${loading ? 'still buffers' : 'plays'}', () async {
      final directory = await Directory.systemTemp.createTemp('navis-mix-');
      final (handler, player, database) = await createHandler(directory, 3);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.replaceQueue(['song-0']);
      // The mix starts once the replace returned; the song may still buffer.
      if (loading) player.state = ProcessingState.buffering;
      final loads = player.sourceLoads;
      final seeks = player.seekCalls;

      await handler.retainCurrentSongAsQueue('song-0');
      await handler.addToQueue(['song-1']);
      await pumpEventQueue(times: 50);

      expect(handler.snapshot.queueSongIds, ['song-0', 'song-1']);
      expect(handler.snapshot.currentSongId, 'song-0');
      expect(player.sourceLoads, loads);
      expect(player.seekCalls, seeks);
      expect(player.playing, isTrue);
    });
  }

  for (final sameVibes in [false, true]) {
    group('${sameVibes ? 'Same Vibes' : 'Server Mix'} from a tap', () {
      for (final (name, edit) in <(String, Future<void> Function(_Tap))>[
        ('Play Next', (t) => t.handler.playNext(['song-5'])),
        ('Add to Queue', (t) => t.handler.addToQueue(['song-5'])),
      ]) {
        test('$name still running when the lookup returns stays', () async {
          final t = await _Tap.create(sameVibes: sameVibes);
          final (:done) = await t.tap();
          final gate = Completer<void>();
          t.player
            ..insertGate = gate
            ..appendGate = gate;
          Object? failed;
          final edited = edit(t).catchError((Object e) {
            failed = e;
          });
          await t.settle();
          t.answer.complete(_similar);
          await t.settle();
          gate.complete();
          await edited;
          await done;
          await t.settle();
          expect(failed, isNull);
          expect(t.queue, ['song-0', 'song-5', 'song-1']);
          expect(t.active, isTrue);
        });
      }

      for (final (name, edit) in <(String, Future<void> Function(_Tap))>[
        ('removing the song', (t) => t.handler.removeAt(0)),
        ('clearing the queue', (t) => t.handler.clearQueue()),
      ]) {
        test('$name as the lookup returns leaves it empty', () async {
          final t = await _Tap.create(sameVibes: sameVibes);
          final (:done) = await t.tap();
          t.answer.complete(_similar);
          await edit(t);
          await done;
          await t.settle();
          expect(t.queue, isEmpty);
          expect(t.player.playing, isFalse);
        });
      }

      // The edit has not reached the queue the mix looks at (#1035).
      for (final (name, edit) in <(String, Future<void> Function(_Tap))>[
        ('removing the song', (t) => t.handler.removeAt(0)),
        ('clearing the queue', (t) => t.handler.clearQueue()),
      ]) {
        test('$name, still running when the lookup returns', () async {
          final t = await _Tap.create(sameVibes: sameVibes);
          final (:done) = await t.tap();
          final gate = Completer<void>();
          t.player
            ..stopGate = gate
            ..removeGate = gate;
          final edited = edit(t);
          await t.settle();
          t.answer.complete(_similar);
          await t.settle();
          // In flight: the edit is held when the similar songs arrive.
          final held = t.queue.toList();
          gate.complete();
          await edited;
          await done;
          await t.settle();
          expect(t.queue, isEmpty, reason: 'queue while held: $held');
          expect(t.player.playing, isFalse);
        });
      }

      test('repeat and shuffle chosen during the lookup stay', () async {
        final t = await _Tap.create(sameVibes: sameVibes);
        final (:done) = await t.tap();
        await t.handler.setRepeatMode(AudioServiceRepeatMode.one);
        await t.handler.setShuffleMode(AudioServiceShuffleMode.all);
        t.answer.complete(_similar);
        await done;
        await t.settle();
        final playback = t.handler.playbackState.value;
        expect(playback.repeatMode, AudioServiceRepeatMode.one);
        expect(playback.shuffleMode, AudioServiceShuffleMode.all);
        expect(t.queue, containsAll(['song-0', 'song-1']));
        expect(t.handler.snapshot.currentSongId, 'song-0');
      });

      test('a mix started on another song while it loads wins', () async {
        final t = await _Tap.create(sameVibes: sameVibes);
        final (done, load) = await t.tapAndHoldLoad();
        final hand = t.start('song-3');
        await t.asked.future;
        load.complete();
        await t.settle();
        t.answer.complete(_similar);
        await hand;
        await done;
        await t.settle();
        expect(t.queue, ['song-3', 'song-1']);
      });

      test(
        'a mix started by hand while it loads reports its failure',
        () async {
          final t = await _Tap.create(sameVibes: sameVibes);
          final (done, load) = await t.tapAndHoldLoad();
          final hand = t.start('song-0');
          await t.asked.future;
          load.complete();
          await t.settle();
          t.answer.completeError(Exception('boom'));
          await hand;
          await done;
          await t.settle();
          expect(t.error, isNotNull);
        },
      );

      test('a mix switched on and off while it loads stays off', () async {
        final t = await _Tap.create(sameVibes: sameVibes);
        final (done, load) = await t.tapAndHoldLoad();
        final hand = t.start('song-0');
        await t.asked.future;
        t.stop();
        load.complete();
        await t.settle();
        t.answer.complete(_similar);
        await hand;
        await done;
        await t.settle();
        expect(t.active, isFalse);
        expect(t.queue, ['song-0']);
      });
    });
  }

  test('with every similar-song service off, none is asked', () async {
    final t = await _Tap.create(
      sameVibes: true,
      policy: const IntegrationPolicy(
        disabledKeys: {'deezer.sameVibes', 'lastfm.sameVibes'},
        lastFmVerified: true,
      ),
      disabled: {'deezer.sameVibes', 'lastfm.sameVibes'},
    );
    final (:done) = await t.tap();
    t.answer.complete(_similar);
    await done;
    await t.settle();
    // The user's own server still picks the songs.
    expect(t.queue, ['song-0', 'song-1']);
    verifyZeroInteractions(t.lastFm);
    expect(t.requested, isEmpty);
  });
}
