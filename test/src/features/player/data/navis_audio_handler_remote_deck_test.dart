import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'fake_remote_transport.dart';
import 'navis_audio_handler_navigation_harness.dart';

RemoteMedia _map(AudioSource source) => RemoteMedia(
  url: Uri.parse('https://renderer.example.invalid/${source.hashCode}'),
  mime: 'audio/flac',
  duration: const Duration(minutes: 3),
);

/// A remote deck that records every local-only write the handler makes.
class _Deck extends RemoteNavisPlayer {
  new(RemoteTransport transport)
    : super(
        transport,
        _map,
        capabilities: const CastCapabilities(
          seek: true,
          gapless: true,
          volume: true,
        ),
      );
  final volumes = <double>[];
  final speeds = <double>[];
  final replayGain = <String>[];

  @override
  Future<void> setVolume(double volume) {
    volumes.add(volume);
    return super.setVolume(volume);
  }

  @override
  Future<void> setSpeed(double speed) {
    speeds.add(speed);
    return super.setSpeed(speed);
  }

  @override
  Future<void> setReplayGainLevels({
    required Map<IndexedAudioSource, double> bySource,
    bool live = false,
  }) {
    replayGain.add('levels');
    return super.setReplayGainLevels(bySource: bySource, live: live);
  }

  @override
  Future<void> setReplayGainBoost({
    required double currentDb,
    Map<IndexedAudioSource, double> bySource = const {},
    Map<IndexedAudioSource, int> durationMsBySource = const {},
  }) {
    replayGain.add('boost');
    return super.setReplayGainBoost(
      currentDb: currentDb,
      bySource: bySource,
      durationMsBySource: durationMsBySource,
    );
  }
}

/// Handler consumers of a remote deck's `isRemote` / reduced capabilities: no
/// local-only path (crossfade, EQ, ReplayGain, warm mute, ducking, offset and
/// bridge seeks, recovery, watchdogs) touches it. The deck is injected through
/// the handler's test `playerFactory`, as the output switch will build it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.linux);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  late FakeRemoteTransport transport;
  late List<_Deck> decks;
  late NavisAudioHandler handler;

  _Deck deck() => decks.last;

  Future<void> make({
    bool crossfade = false,
    bool Function()? readCrossfade,
    String replayGainMode = 'off',
    bool useDeckParameter = false,
    EqCapabilities? equalizerCapabilities,
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    BridgeSidecar? sidecar,
  }) async {
    transport = FakeRemoteTransport();
    decks = [];
    final directory = await Directory.systemTemp.createTemp('navis-remote-');
    final initial = useDeckParameter ? _Deck(transport) : null;
    if (initial != null) decks.add(initial);
    final (created, _, database) = await createHandler(
      directory,
      3,
      sidecarStreams: true,
      cacheSongs: false,
      nextSongPrefetchAllowed: false,
      supportsTranscodeOffset: true,
      crossfade: crossfade,
      readCrossfade: readCrossfade,
      replayGainMode: replayGainMode,
      replayGainUntaggedDb: -6,
      equalizerCapabilities: equalizerCapabilities,
      timeouts: timeouts,
      sidecarDownloader: sidecar,
      deck: initial,
      deckFactory: useDeckParameter
          ? null
          : () {
              final built = _Deck(transport);
              decks.add(built);
              return built;
            },
      seed: (db) => db.libraryDao.upsertSongs([
        for (var i = 0; i < 3; i++)
          SongsTableCompanion.insert(
            id: 'song-$i',
            title: 'Song $i',
            duration: const Value(180),
            suffix: const Value('flac'),
            bitRate: const Value(1000),
          ),
      ]),
    );
    handler = created;
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
  }

  /// [settleQueue] without its native-mirror cast to the harness fake.
  Future<void> settle() async {
    if (handler.snapshot.isLoading) {
      await handler.snapshotStream.firstWhere((s) => !s.isLoading);
    }
    for (var i = 0; i < 10000 && !handler.debugQueueLaneIdle; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    await pumpEventQueue();
  }

  Future<void> start({int startIndex = 1}) async {
    await handler.replaceQueue(
      ['song-0', 'song-1', 'song-2'],
      startIndex: startIndex,
      expandMatchFlows: false,
    );
    await settle();
    await handler.play();
    await pumpEventQueue();
  }

  group('crossfade', () {
    test('a remote deck at start builds no second deck', () async {
      await make(crossfade: true);
      expect(handler.debugInactiveDeck, isNull);
      expect(fade(handler)['enabled'], isFalse);
    });

    test('crossfade turned on mid-cast builds no deck', () async {
      var on = false;
      await make(readCrossfade: () => on);
      on = true;
      await handler.applyRuntimeSettings();
      expect(handler.debugInactiveDeck, isNull);
      expect(fade(handler)['enabled'], isFalse);
    });
  });

  group('equalizer', () {
    test('is unavailable on a remote deck', () async {
      await make(
        useDeckParameter: true,
        equalizerCapabilities: EqCapabilities.available,
      );
      expect(handler.equalizerCapabilities.supported, isFalse);
    });

    test('never rebuilds the player', () async {
      await make();
      final before = decks.length;
      await handler.debugRebuildPlayerWithoutEqualizer();
      expect(decks, hasLength(before));
      expect(handler.debugActivePlayer, same(decks.last));
    });
  });

  group('volume, ReplayGain and speed', () {
    test('no gain, volume write or speed reaches the remote deck', () async {
      await make(replayGainMode: 'track');
      await start();
      await handler.setVolume(0.5);
      await handler.setPlaybackSpeed(1.5);
      await handler.applyRuntimeSettings();
      expect(deck().volumes, isEmpty);
      expect(deck().speeds, isEmpty);
      expect(deck().replayGain, isEmpty);
    });

    test('skipping to a cold item arms no warm mute', () async {
      await make();
      await start();
      handler.debugArmWarmMute(handler.currentMediaItem);
      await pumpEventQueue();
      expect(deck().volumes, isEmpty);
      expect(transport.calls, isNot(contains('setVolume')));
    });
  });

  group('recovery', () {
    test('timeout recovery sends no pause, stop or volume', () async {
      await make();
      await start();
      transport.calls.clear();
      final abandoned = deck();
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue(times: 30);
      expect(decks.length, greaterThan(1));
      expect(abandoned.volumes, isEmpty);
      expect(
        transport.calls,
        everyElement(isNot(anyOf('pause', 'stop', 'setVolume'))),
      );
    });

    test('remote playback failure recovery returns at once', () async {
      await make();
      await start();
      transport.calls.clear();
      final loads = transport.loads.length;
      await handler.debugRecoverCurrentSong();
      expect(transport.loads, hasLength(loads));
      expect(transport.calls, isEmpty);
    });

    test('the handler stall watchdog stays off', () async {
      await make(
        timeouts: const NavisPlaybackTimeouts(
          remoteStall: Duration(milliseconds: 100),
          remoteLoad: Duration(milliseconds: 100),
        ),
      );
      await start();
      final loads = transport.loads.length;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(transport.loads, hasLength(loads));
    });
  });

  group('audio session', () {
    test(
      'interruptions and headphone removal leave the renderer alone',
      () async {
        await make();
        await start();
        final session = TestAudioSession();
        handler.debugWireAudioSession(session);
        addTearDown(session.close);
        transport.calls.clear();
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.duck),
        );
        session.noisy.add(null);
        await pumpEventQueue();
        expect(transport.calls, isEmpty);
        expect(deck().volumes, isEmpty);
        expect(handler.playbackState.value.playing, isTrue);
      },
    );
  });

  group('seek', () {
    test('a far seek is native: no offset or bridge reload', () async {
      // A slow link and a lossless song: a local deck would bridge the seek.
      await make(sidecar: BridgeSidecar()..rate = 10000);
      await start();
      final loads = transport.loads.length;
      // The deck shows buffering until the renderer's start window ends.
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      await handler.seek(const Duration(seconds: 90));
      await settle();
      expect(transport.loads, hasLength(loads));
      expect(transport.seeks, contains(const Duration(seconds: 90)));
      expect(handler.mediaItem.value?.extras?['bridgeFormat'], isNull);
    });
  });
}
