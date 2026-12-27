import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart' show TargetPlatform;
import 'package:audio_service/audio_service.dart'
    show
        AndroidPlaybackInfo,
        AudioServiceRepeatMode,
        AndroidVolumeControlType,
        AndroidVolumeDirection,
        AudioProcessingState,
        LocalAndroidPlaybackInfo,
        MediaItem,
        RemoteAndroidPlaybackInfo;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';

import 'fake_remote_transport.dart';
import 'navis_audio_handler_navigation_harness.dart';

RemoteMedia _map(AudioSource source) {
  final tag = source is IndexedAudioSource ? source.tag : null;
  final station = tag is MediaItem && tag.extras?['isRadio'] == true;
  return RemoteMedia(
    url: Uri.parse('https://renderer.example.invalid/${source.hashCode}'),
    mime: station ? 'audio/mpeg' : 'audio/flac',
    duration: station ? null : const Duration(minutes: 3),
    ranged: !station,
    live: station,
  );
}

/// A remote deck that records every local-only write the handler makes.
class _Deck extends RemoteNavisPlayer {
  new(
    RemoteTransport transport, {
    CastCapabilities capabilities = const CastCapabilities(
      seek: true,
      gapless: true,
      volume: true,
    ),
    RenderCache? render,
    void Function()? onUnplayable,
  }) : _calls = (transport as FakeRemoteTransport).calls,
       super(
         transport,
         _map,
         capabilities: capabilities,
         render: render,
         onUnplayable: onUnplayable,
       );
  final List<String> _calls;
  final volumes = <double>[];
  final speeds = <double>[];
  var abandoned = false;
  var disposed = false;
  var throwOnAbandon = false;

  @override
  void abandon() {
    abandoned = true;
    if (throwOnAbandon) throw StateError('abandon failed');
    super.abandon();
  }

  @override
  Future<void> dispose() {
    disposed = true;
    return super.dispose();
  }

  final replayGain = <String>[];

  @override
  Future<void> setVolume(double volume) {
    volumes.add(volume);
    return super.setVolume(volume);
  }

  @override
  Future<void> setSpeed(double speed) {
    speeds.add(speed);
    _calls.add('deck.setSpeed');
    return super.setSpeed(speed);
  }

  @override
  Future<EqualizerStateMessage> setEqualizer(
    EqualizerConfigurationMessage configuration,
  ) {
    _calls.add('deck.setEqualizer');
    return super.setEqualizer(configuration);
  }

  @override
  Future<void> setReplayGainLevels({
    required Map<IndexedAudioSource, double> bySource,
    bool live = false,
  }) {
    replayGain.add('levels');
    _calls.add('deck.replayGain');
    return super.setReplayGainLevels(bySource: bySource, live: live);
  }

  @override
  Future<void> setReplayGainBoost({
    required double currentDb,
    Map<IndexedAudioSource, double> bySource = const {},
    Map<IndexedAudioSource, int> durationMsBySource = const {},
  }) {
    replayGain.add('boost');
    _calls.add('deck.replayGain');
    return super.setReplayGainBoost(
      currentDb: currentDb,
      bySource: bySource,
      durationMsBySource: durationMsBySource,
    );
  }
}

/// A Cast-like remote deck: its renderer can change its rate.
class _RateDeck extends _Deck {
  new(FakeRateTransport super.transport)
    : super(
        capabilities: const CastCapabilities(
          seek: true,
          gapless: true,
          volume: true,
          speed: true,
        ),
      );
}

/// A remote deck that claims crossfade (a rendering UPnP deck) and records
/// what the handler pushes.
class _XDeck extends _Deck {
  new(super.transport, {this.point});
  final pushed = <CrossfadeSpec?>[];
  ({int? index, Duration position})? point;

  @override
  CastCapabilities get capabilities =>
      const CastCapabilities(seek: true, gapless: true, crossfade: true);

  @override
  ({int? index, Duration position}) get handBackPoint =>
      point ?? super.handBackPoint;

  @override
  Future<void> setCrossfade(CrossfadeSpec? spec) {
    _calls.add('deck.setCrossfade');
    pushed.add(spec);
    return super.setCrossfade(spec);
  }
}

/// A crossfading remote deck that cannot take the loop mode (an earlier step
/// of the recovery's state restore fails).
class _LoopFailingDeck extends _XDeck {
  new(super.transport);

  @override
  Future<void> setLoopMode(LoopMode mode) => Future.error(StateError('loop'));
}

/// A remote deck whose renderer refuses every queue.
class _RefusingDeck extends _Deck {
  new(super.transport);

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) => Future.error(StateError('refused'));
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
  late List<ControllableAudioPlayer> localDecks;
  late NavisAudioHandler handler;
  var locals = 0;
  late NavisDatabase db;

  _Deck deck() => decks.last;

  Future<void> make({
    bool crossfade = false,
    bool Function()? readCrossfade,
    String replayGainMode = 'off',
    bool? replayGainInPipeline,
    bool useDeckParameter = false,
    EqCapabilities? equalizerCapabilities,
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    BridgeSidecar? sidecar,
    bool? desktop,
    int songSeconds = 180,
    int songs = 3,
    NavisPlayer Function()? build,
    NavisPlayer Function()? crossfadeBuild,
    ScrobbleService? scrobbles,
    bool Function(Uri)? radioAllowed,
    Future<bool> Function()? deviceConnected,
    PlaybackSourceResolver Function(PlaybackSourceResolver)? wrapResolver,
  }) async {
    transport = FakeRemoteTransport();
    decks = [];
    localDecks = [];
    locals = 0;
    final directory = await Directory.systemTemp.createTemp('navis-remote-');
    final initial = useDeckParameter ? _Deck(transport) : null;
    if (initial != null) decks.add(initial);
    final (created, _, database) = await createHandler(
      directory,
      songs,
      sidecarStreams: true,
      cacheSongs: false,
      nextSongPrefetchAllowed: false,
      supportsTranscodeOffset: true,
      crossfade: crossfade,
      readCrossfade: readCrossfade,
      replayGainMode: replayGainMode,
      replayGainInPipeline: replayGainInPipeline,
      replayGainUntaggedDb: -6,
      equalizerCapabilities: equalizerCapabilities,
      timeouts: timeouts,
      sidecarDownloader: sidecar,
      desktopRuntimeOverride: desktop,
      deck: initial,
      scrobbleService: scrobbles,
      readRadioPlaybackAllowed: radioAllowed,
      checkDeviceConnected: deviceConnected,
      crossfadeDeckFactory: crossfadeBuild,
      wrapResolver: wrapResolver,
      deckFactory: useDeckParameter
          ? null
          : build ??
                () {
                  final built = _Deck(transport);
                  decks.add(built);
                  return built;
                },
      seed: (db) => db.libraryDao.upsertSongs([
        for (var i = 0; i < songs; i++)
          SongsTableCompanion.insert(
            id: 'song-$i',
            title: 'Song $i',
            duration: Value(songSeconds),
            suffix: const Value('flac'),
            bitRate: const Value(1000),
          ),
      ]),
    );
    handler = created;
    db = database;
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

  test(
    'a cross-fade deck is dropped when a rebuild lands on a remote deck',
    () async {
      // The setting stays on; only the active deck decides what it can do.
      await make(
        crossfade: true,
        build: () {
          final first = decks.isEmpty && locals == 0;
          if (first) {
            locals++;
            return ControllableAudioPlayer();
          }
          final built = _Deck(transport);
          decks.add(built);
          return built;
        },
      );
      expect(handler.debugInactiveDeck, isNotNull);
      expect(fade(handler)['enabled'], isTrue);
      await start();
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer, same(decks.last));
      expect(handler.debugInactiveDeck, isNull);
      expect(fade(handler)['enabled'], isFalse);
    },
  );

  group('crossfade on a rendering remote deck (BE-31 C)', () {
    _XDeck x() => decks.last as _XDeck;

    Future<void> makeX({bool Function()? on}) => make(
      crossfade: true,
      readCrossfade: on,
      build: () {
        final built = ControllableAudioPlayer()..simulateProgress = true;
        localDecks.add(built);
        return built;
      },
    );

    test(
      'a deck that reports crossfade never gets a local fade player',
      () async {
        await makeX();
        await start();
        await handler.switchOutput(() {
          final built = _XDeck(transport);
          decks.add(built);
          return built;
        });
        expect(handler.debugInactiveDeck, isNull);
        expect(fade(handler)['enabled'], isFalse);
      },
    );

    test('timeout recovery pushes the crossfade even when the state restore '
        'before it failed (own try)', () async {
      await make(
        crossfade: true,
        build: () {
          if (decks.isEmpty && locals == 0) {
            locals++;
            return ControllableAudioPlayer();
          }
          final built = _LoopFailingDeck(transport);
          decks.add(built);
          return built;
        },
      );
      await start();
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer, same(decks.last));
      expect(x().pushed.single?.duration, const Duration(seconds: 5));
    });

    test('the deck gets the spec before its first load', () async {
      await makeX();
      await start();
      transport.calls.clear();
      await handler.switchOutput(() {
        final built = _XDeck(transport);
        decks.add(built);
        return built;
      });
      expect(x().pushed.single?.duration, const Duration(seconds: 5));
      expect(x().pushed.single?.type, 'normal');
      expect(
        transport.calls.indexOf('deck.setCrossfade'),
        lessThan(transport.calls.indexOf('load')),
      );
    });

    test('setting off mid-cast reaches the deck', () async {
      var on = true;
      await makeX(on: () => on);
      await start();
      await handler.switchOutput(() {
        final built = _XDeck(transport);
        decks.add(built);
        return built;
      });
      on = false;
      await handler.applyRuntimeSettings();
      expect(x().pushed.last, isNull);
      on = true;
      await handler.applyRuntimeSettings();
      expect(x().pushed.last, isNotNull);
    });

    test(
      'hand-back takes index AND position from the deck point (note 3)',
      () async {
        await makeX();
        await start();
        await handler.switchOutput(() {
          final built = _XDeck(
            transport,
            point: (index: 2, position: const Duration(seconds: 3)),
          );
          decks.add(built);
          return built;
        });
        await handler.switchOutput(null);
        await pumpEventQueue(times: 30);
        expect(handler.debugActivePlayer.isRemote, isFalse);
        expect(handler.debugActivePlayer.currentIndex, 2);
        expect(handler.currentMediaItem?.id, 'song-2');
        expect(
          handler.debugActivePlayer.position.inMilliseconds,
          closeTo(3000, 500),
        );
        // note 5: the phone starts N+1 itself, with no fade of its own.
        expect(handler.debugInactiveDeck?.volume ?? 0, 0);
        expect(
          (handler.debugActivePlayer as ControllableAudioPlayer).volume,
          closeTo(1, 0.001),
        );
      },
    );

    test('an explicit hand-back position keeps the deck index', () async {
      await makeX();
      await start();
      await handler.switchOutput(() {
        final built = _XDeck(
          transport,
          point: (index: 2, position: const Duration(seconds: 3)),
        );
        decks.add(built);
        return built;
      });
      await handler.switchOutput(null, position: const Duration(seconds: 7));
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer.currentIndex, 1);
      expect(
        handler.debugActivePlayer.position.inMilliseconds,
        closeTo(7000, 500),
      );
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

  group('speed on a rate-capable remote deck (C7)', () {
    late FakeRateTransport rates;

    Future<void> makeRate() => make(
      build: () {
        final built = _RateDeck(rates);
        decks.add(built);
        return built;
      },
    );

    setUp(() => rates = FakeRateTransport());

    test('speed reaches the renderer, pitch never does', () async {
      await makeRate();
      await start();
      await handler.setPlaybackAdjustments(
        const PlaybackAdjustments(speed: 1.5, pitchSemitones: 3),
      );
      await pumpEventQueue();
      expect(rates.rates, [1.5]);
      expect(deck().pitch, 1);
    });

    test('a station stays at 1x; songs get the saved speed back', () async {
      await makeRate();
      await start();
      await handler.setPlaybackSpeed(1.5);
      await pumpEventQueue();
      expect(rates.rates, [1.5]);
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example/live',
      );
      await settle();
      expect(rates.rates.last, 1, reason: 'radio plays at 1x');
      expect(deck().speed, 1);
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
      // Off desktop nothing else stops the arm: only the remote guard does.
      await make(desktop: false);
      await start();
      handler.debugArmWarmMute(handler.queue.value[2]);
      await pumpEventQueue();
      expect(handler.debugWarmMuteArmed, isFalse);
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
      expect(handler.debugRemoteStallTimerArmed, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(handler.debugRemoteStallTimerArmed, isFalse);
      expect(transport.loads, hasLength(loads));
    });
  });

  group('sidecar', () {
    test('navigating starts no sidecar download', () async {
      final sidecar = BridgeSidecar();
      await make(sidecar: sidecar);
      await start();
      await handler.skipToQueueItem(2);
      await settle();
      expect(sidecar.starts, 0);
    });

    test('no navigation waits on a sidecar download', () async {
      await make(sidecar: BridgeSidecar());
      await start();
      expect(handler.debugSidecarWaitFor(handler.queue.value[2]), isNull);
    });

    test('a download started before the switch is cancelled', () async {
      final sidecar = BridgeSidecar()..song = 'song-1';
      await make(sidecar: sidecar);
      await start();
      handler.debugRepublishQueueItem(1);
      await pumpEventQueue();
      expect(sidecar.song, isNull);
    });
  });

  group('position discontinuity', () {
    test('an advance onto an offset entry does not reseek it', () async {
      await make();
      await start();
      handler.debugSetQueueItemOffset(2, const Duration(seconds: 30));
      final seeks = handler.debugSeekRevision;
      transport.emit(RemoteAdvanced(transport.next!.token));
      await pumpEventQueue(times: 30);
      expect(handler.currentMediaItem?.id, 'song-2');
      expect(handler.debugSeekRevision, seeks);
    });
  });

  group('transcode end', () {
    test(
      'a renderer ending a cut-looking offset stream is not retried',
      () async {
        // The renderer's file ends at 3 min while the song is 10 min long.
        await make(songSeconds: 600);
        await start(startIndex: 2);
        handler.debugSetQueueItemOffset(2, const Duration(seconds: 30));
        transport.emit(const RemotePositionChanged(Duration(seconds: 47)));
        await pumpEventQueue(times: 30);
        // A pause and resume re-sample the playing occurrence.
        await handler.pause();
        await handler.play();
        await pumpEventQueue(times: 30);
        transport.calls.clear();
        final loads = transport.loads.length;
        transport.emit(const RemoteEnded());
        await pumpEventQueue(times: 50);
        expect(transport.calls, isNot(contains('pause')));
        expect(transport.loads, hasLength(loads));
      },
    );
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

  group('switchOutput', () {
    // The handler starts local (its `playerFactory` builds fake native decks);
    // the cast controller hands switchOutput the remote deck's factory.
    var localBuildFails = false;
    setUp(() => localBuildFails = false);

    Completer<void>? localLoadGate;
    setUp(() => localLoadGate = null);

    Future<void> makeLocal({
      int songs = 3,
      bool crossfade = false,
      NavisPlayer Function()? crossfadeBuild,
      ScrobbleService? scrobbles,
      bool Function(Uri)? radioAllowed,
      Future<bool> Function()? deviceConnected,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      PlaybackSourceResolver Function(PlaybackSourceResolver)? wrapResolver,
    }) => make(
      songs: songs,
      wrapResolver: wrapResolver,
      deviceConnected: deviceConnected,
      timeouts: timeouts,
      crossfade: crossfade,
      crossfadeBuild: crossfadeBuild,
      scrobbles: scrobbles,
      radioAllowed: radioAllowed,
      build: () {
        if (localBuildFails) throw StateError('no local deck');
        final built = ControllableAudioPlayer()
          ..simulateProgress = true
          ..loadGate = localLoadGate;
        localDecks.add(built);
        return built;
      },
    );

    NavisPlayer remoteDeck() {
      final built = _Deck(transport);
      decks.add(built);
      return built;
    }

    ControllableAudioPlayer active() =>
        handler.debugActivePlayer as ControllableAudioPlayer;

    // BE-37: on Android a song whose rolling-cache download is still running
    // is a bare lock-cache writer without a MediaItem tag; the cast bridge
    // reads format and duration from the tag and cannot present such a source.
    group('songs still downloading (BE-37)', () {
      Future<void> makeDownloading() async {
        final directory = await Directory.systemTemp.createTemp('navis-lock-');
        addTearDown(() => directory.delete(recursive: true));
        await makeLocal(
          wrapResolver: (base) =>
              FreshRangeResolver(base, directory, <WarmRangeSource>[]),
        );
      }

      Iterable<IndexedAudioSource> writers(NavisPlayer player) =>
          // ignore: experimental_member_use, the rolling-cache writer type
          player.sequence.whereType<LockCachingAudioSource>();

      test('the remote deck queues every lock-cached song tagged', () async {
        await makeDownloading();
        await start();
        await handler.switchOutput(remoteDeck);
        final sequence = decks.single.sequence;
        expect(sequence, hasLength(3));
        expect(writers(decks.single), isEmpty);
        for (final source in sequence) {
          expect(source.tag, isA<MediaItem>());
        }
        expect(sequence.map((s) => (s.tag as MediaItem).id), [
          'song-0',
          'song-1',
          'song-2',
        ]);
      });

      test(
        'a local deck still gets the bare writer, again after hand-back',
        () async {
          await makeDownloading();
          await start();
          expect(writers(active()), hasLength(3));
          await handler.switchOutput(remoteDeck);
          await handler.switchOutput(null);
          await pumpEventQueue(times: 30);
          expect(handler.debugActivePlayer.isRemote, isFalse);
          expect(writers(active()), hasLength(3));
        },
      );

      test('a song inserted while casting is queued tagged', () async {
        await makeDownloading();
        await start();
        await handler.switchOutput(remoteDeck);
        await handler.playNext(['song-2'], expandMatchFlows: false);
        await settle();
        expect(decks.single.sequence, hasLength(4));
        expect(writers(decks.single), isEmpty);
        for (final source in decks.single.sequence) {
          expect(source.tag, isA<MediaItem>());
        }
      });
    });

    test('the output factory beats the test player factory', () async {
      await makeLocal();
      await start();
      final locals = localDecks.length;
      await handler.switchOutput(remoteDeck);
      expect(handler.debugActivePlayer, same(decks.single));
      expect(handler.debugActivePlayer.isRemote, isTrue);
      expect(localDecks, hasLength(locals));
    });

    test(
      'local, remote, local keeps index, position, queue and volume',
      () async {
        await makeLocal();
        await start();
        await handler.setVolume(0.6);
        localDecks.first.simulatedPosition = const Duration(seconds: 42);
        await handler.switchOutput(remoteDeck);
        expect(transport.loads.last.current.token, isNotNull);
        expect(handler.currentMediaItem?.id, 'song-1');
        expect(
          handler.debugActivePlayer.position.inMilliseconds,
          closeTo(42000, 500),
        );
        expect(transport.calls, isNot(contains('setVolume')));
        expect(decks.single.volumes, isEmpty);
        await handler.switchOutput(null);
        await pumpEventQueue(times: 30);
        expect(handler.debugActivePlayer.isRemote, isFalse);
        expect(handler.currentMediaItem?.id, 'song-1');
        expect(handler.queue.value.map((i) => i.id), [
          'song-0',
          'song-1',
          'song-2',
        ]);
        expect(handler.debugActivePlayer.currentIndex, 1);
        expect(
          handler.debugActivePlayer.position.inMilliseconds,
          closeTo(42000, 500),
        );
        expect(active().volume, closeTo(0.6, 0.001));
        expect(handler.playbackState.value.playing, isTrue);
      },
    );

    test('a rendering deck has EQ and speed before its first load, and takes '
        'ReplayGain levels (a plain one does not)', () async {
      await makeLocal();
      await start();
      await handler.setPlaybackSpeed(1.25);
      final tmp = await Directory.systemTemp.createTemp('navis-render-');
      addTearDown(() => tmp.delete(recursive: true));
      final cache = RenderCache(
        dir: tmp,
        freeBytes: (_) async => null,
        render: ({
          required input,
          required out,
          required spec,
          required sourceDuration,
          required cancel,
        }) async => (file: out, duration: sourceDuration, sampleRate: 44100),
      );
      addTearDown(cache.close);
      transport.calls.clear();
      await handler.switchOutput(() {
        final built = _Deck(transport, render: cache);
        decks.add(built);
        return built;
      });
      // The load waits for the (real file IO) render.
      for (var i = 0; i < 1500 && !transport.calls.contains('load'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final calls = transport.calls;
      expect(calls, contains('load'));
      for (final before in ['deck.setEqualizer', 'deck.setSpeed']) {
        expect(calls, contains(before));
        expect(calls.indexOf(before), lessThan(calls.indexOf('load')));
      }
      await handler.debugSendReplayGainBoostTo(decks.single);
      expect(decks.single.replayGain, isNotEmpty);
      final plain = _Deck(transport);
      await handler.debugSendReplayGainBoostTo(plain);
      expect(plain.replayGain, isEmpty);
    });

    test('pipeline ReplayGain levels reach a rendering deck before its first '
        'load', () async {
      await make(replayGainMode: 'track', replayGainInPipeline: true);
      await start();
      final tmp = await Directory.systemTemp.createTemp('navis-render-');
      addTearDown(() => tmp.delete(recursive: true));
      final cache = RenderCache(
        dir: tmp,
        freeBytes: (_) async => null,
        render: ({
          required input,
          required out,
          required spec,
          required sourceDuration,
          required cancel,
        }) async => (file: out, duration: sourceDuration, sampleRate: 44100),
      );
      addTearDown(cache.close);
      transport.calls.clear();
      await handler.switchOutput(() {
        final built = _Deck(transport, render: cache);
        decks.add(built);
        return built;
      });
      for (var i = 0; i < 1500 && !transport.calls.contains('load'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final calls = transport.calls;
      expect(calls, contains('load'));
      expect(calls, contains('deck.replayGain'));
      expect(calls.indexOf('deck.replayGain'), lessThan(calls.indexOf('load')));
    });

    test('hand-back restores the local speed and pitch (C7)', () async {
      await makeLocal();
      await start();
      await handler.setPlaybackAdjustments(
        const PlaybackAdjustments(speed: 1.5, pitchSemitones: 3),
      );
      final rateTransport = FakeRateTransport();
      await handler.switchOutput(() {
        final built = _RateDeck(rateTransport);
        decks.add(built);
        return built;
      });
      await settle();
      expect(rateTransport.rates, [1.5]);
      expect(decks.single.pitch, 1);
      await handler.switchOutput(null);
      await pumpEventQueue(times: 30);
      expect(active().speed, 1.5);
      expect(active().pitch, isNot(1));
    });

    test('timeout recovery while remote stays remote', () async {
      await makeLocal();
      await start();
      await handler.switchOutput(remoteDeck);
      final locals = localDecks.length;
      final before = handler.debugActivePlayer;
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer, isNot(same(before)));
      expect(handler.debugActivePlayer.isRemote, isTrue);
      expect(localDecks, hasLength(locals));
    });

    test('the equalizer rebuild is a no-op after a switch to remote', () async {
      await makeLocal();
      await start();
      await handler.switchOutput(remoteDeck);
      final before = handler.debugActivePlayer;
      final locals = localDecks.length;
      await handler.debugRebuildPlayerWithoutEqualizer();
      expect(handler.debugActivePlayer, same(before));
      expect(localDecks, hasLength(locals));
      expect(handler.equalizerCapabilities.supported, isFalse);
    });

    test('the old remote deck is abandoned by the switch', () async {
      await makeLocal();
      await start();
      await handler.switchOutput(remoteDeck);
      final old = decks.single;
      await handler.switchOutput(remoteDeck);
      expect(old.abandoned, isTrue);
      expect(decks.last.abandoned, isFalse);
      await handler.switchOutput(null);
      expect(decks.last.abandoned, isTrue);
    });

    test('a switch resets a stale duck and a stale interruption', () async {
      await makeLocal();
      await start();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      addTearDown(session.close);
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await pumpEventQueue();
      expect(active().volume, closeTo(0.4, 0.001));
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      await pumpEventQueue();
      expect(active().playing, isFalse);
      await handler.switchOutput(remoteDeck, play: true);
      await pumpEventQueue(times: 30);
      // The pause interruption must not block the remote deck's play.
      expect(handler.debugActivePlayer.playing, isTrue);
      // The duck end arrives while remote and is ignored.
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      await handler.switchOutput(null, play: false);
      await pumpEventQueue(times: 30);
      expect(active().volume, closeTo(1, 0.001));
    });

    test('back to local with crossfade on builds the crossfade deck', () async {
      await makeLocal(crossfade: true);
      expect(handler.debugInactiveDeck, isNotNull);
      await handler.switchOutput(remoteDeck);
      expect(handler.debugInactiveDeck, isNull);
      await handler.switchOutput(null);
      expect(handler.debugInactiveDeck, isNotNull);
      expect(fade(handler)['enabled'], isTrue);
    });

    test('media session and scrobbles follow the remote deck', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles);
      await start();
      await handler.switchOutput(remoteDeck, play: false);
      // The deck ignores renderer reports during its start window.
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      expect(handler.playbackState.value.playing, isFalse);
      scrobbles.nowPlaying.clear();
      transport.emit(const RemoteStateChanged(RemotePlayState.playing));
      await pumpEventQueue(times: 30);
      expect(handler.playbackState.value.playing, isTrue);
      expect(scrobbles.nowPlaying, isEmpty, reason: 'not heard yet');
      transport.emit(RemoteStarted(transport.loads.last.current.token));
      await pumpEventQueue(times: 30);
      expect(scrobbles.nowPlaying, ['song-1']);
      transport.emit(const RemotePositionChanged(Duration(seconds: 150)));
      await pumpEventQueue(times: 30);
      expect(scrobbles.submissions, ['song-1']);
      transport.emit(const RemoteStateChanged(RemotePlayState.paused));
      await pumpEventQueue(times: 30);
      expect(handler.playbackState.value.playing, isFalse);
    });

    test('a song that ended while the app slept is heard (casting-3)', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles);
      await start();
      await handler.switchOutput(remoteDeck);
      await settle();
      transport.emit(RemoteStarted(transport.loads.last.current.token));
      await pumpEventQueue(times: 30);
      scrobbles.nowPlaying.clear();
      scrobbles.submissions.clear();
      // The next status after the sleep: past the flip and already at the end.
      transport
        ..emit(RemoteAdvanced(transport.next!.token))
        ..emit(const RemoteEnded());
      await pumpEventQueue(times: 30);
      expect(handler.currentMediaItem?.id, 'song-2');
      expect(scrobbles.nowPlaying, ['song-2']);
      expect(scrobbles.submissions, ['song-2']);
    });

    test('a song that stopped while the app slept is recorded before the '
        'hand-back (casting-3)', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles);
      await start();
      await handler.switchOutput(remoteDeck);
      await settle();
      transport.emit(RemoteStarted(transport.loads.last.current.token));
      await pumpEventQueue(times: 30);
      scrobbles.nowPlaying.clear();
      final next = transport.next!.token;
      transport.emit(RemoteAdvanced(next));
      await pumpEventQueue(times: 30);
      // The stop counts after its grace, and the controller hands back at once.
      Future<void>? handBack;
      final controller = transport.events.listen((event) {
        if (event is! RemoteExternalTakeover) return;
        handBack = handler.switchOutput(
          null,
          play: false,
          position: Duration.zero,
        );
      });
      addTearDown(controller.cancel);
      transport
        ..emit(RemoteStarted(next))
        ..emit(const RemoteExternalTakeover(stopped: true));
      await pumpEventQueue(times: 30);
      await handBack!;
      await settle();
      expect(handler.currentMediaItem?.id, 'song-2');
      expect(scrobbles.nowPlaying, ['song-2']);
      expect(scrobbles.submissions, isEmpty);
    });

    test('a song the renderer cannot play is skipped, never scrobbled '
        '(casting-3)', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles);
      await start();
      await handler.switchOutput(remoteDeck);
      await handler.skipToQueueItem(0);
      await settle();
      expect(handler.currentMediaItem?.id, 'song-0');
      scrobbles.nowPlaying.clear();
      scrobbles.submissions.clear();
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      transport.emit(const RemoteStateChanged(RemotePlayState.playing));
      await pumpEventQueue(times: 30);
      transport.emit(
        RemoteLoadRefused(
          transport.loads.last.current.token,
          RefusalKind.neverStarted,
        ),
      );
      await settle();
      expect(handler.debugActivePlayer.isRemote, isTrue);
      expect(handler.currentMediaItem?.id, 'song-1');
      expect(handler.queue.value, hasLength(3));
      expect(handler.playbackState.value.playing, isTrue);
      transport.emit(RemoteStarted(transport.loads.last.current.token));
      await pumpEventQueue(times: 30);
      expect(scrobbles.nowPlaying, ['song-1']);
      expect(scrobbles.submissions, isEmpty);
    });

    test('a renderer that fails every song: two skips, one give-up, no race '
        'through the queue (casting-3)', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles, songs: 6);
      await handler.replaceQueue(
        [for (var i = 0; i < 6; i++) 'song-$i'],
        startIndex: 0,
        expandMatchFlows: false,
      );
      await settle();
      await handler.play();
      await pumpEventQueue();
      var givenUp = 0;
      await handler.switchOutput(() {
        final built = _Deck(transport, onUnplayable: () => givenUp++);
        decks.add(built);
        return built;
      });
      await settle();
      scrobbles.nowPlaying.clear();
      final loads = transport.loads.length;
      for (var i = 0; i < 3; i++) {
        transport.emit(
          RemoteLoadRefused(
            transport.loads.last.current.token,
            RefusalKind.refused,
          ),
        );
        await settle();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await settle();
      }
      expect(handler.currentMediaItem?.id, 'song-2');
      expect((givenUp, transport.loads.length), (1, loads + 2));
      expect(handler.queue.value, hasLength(6));
      // The hand-back returns to the song that was cast.
      await handler.switchOutput(null, play: false);
      await settle();
      expect(handler.currentMediaItem?.id, 'song-0');
      expect(scrobbles.nowPlaying, isEmpty);
      expect(scrobbles.submissions, isEmpty);
    });

    test('a give-up hands back to a song already scrobbled: Play does not '
        'count it twice (casting-3)', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles, songs: 6);
      await handler.replaceQueue(
        [for (var i = 0; i < 6; i++) 'song-$i'],
        startIndex: 0,
        expandMatchFlows: false,
      );
      await settle();
      await handler.play();
      await pumpEventQueue();
      // Past the window in which a new session distrusts the clock.
      await Future<void>.delayed(const Duration(milliseconds: 3200));
      const at = Duration(seconds: 150);
      localDecks.first.simulatedPosition = at;
      localDecks.first.playbackEvents.add(localDecks.first.playbackEvent);
      await pumpEventQueue(times: 30);
      expect(scrobbles.submissions, ['song-0']);
      expect(scrobbles.nowPlaying, ['song-0']);
      await handler.switchOutput(remoteDeck);
      await settle();
      for (var i = 0; i < 3; i++) {
        transport.emit(
          RemoteLoadRefused(
            transport.loads.last.current.token,
            RefusalKind.refused,
          ),
        );
        await settle();
      }
      await handler.switchOutput(null, play: false);
      await settle();
      expect(handler.currentMediaItem?.id, 'song-0');
      expect(active().position.inMilliseconds, closeTo(150000, 500));
      await handler.play();
      await Future<void>.delayed(const Duration(milliseconds: 3200));
      active().simulatedPosition = at + const Duration(seconds: 3);
      active().playbackEvents.add(active().playbackEvent);
      await pumpEventQueue(times: 30);
      expect(scrobbles.submissions, ['song-0']);
      expect(scrobbles.nowPlaying, ['song-0']);
    });

    test('Repeat One on a cast: every listen counts', () async {
      final scrobbles = NoopScrobbleService();
      await makeLocal(scrobbles: scrobbles);
      await start();
      await handler.switchOutput(remoteDeck);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await settle();
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      scrobbles.nowPlaying.clear();
      scrobbles.submissions.clear();
      Future<void> emit(RemoteTransportEvent event) async {
        transport.emit(event);
        await pumpEventQueue(times: 30);
      }

      await emit(RemoteStarted(transport.loads.last.current.token));
      await emit(const RemotePositionChanged(Duration(seconds: 150)));
      expect(scrobbles.submissions, ['song-1']);
      final looped = transport.next!.token;
      await emit(RemoteAdvanced(looped));
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      await emit(const RemotePositionChanged(Duration(seconds: 12)));
      await emit(RemoteStarted(looped));
      await emit(const RemotePositionChanged(Duration(seconds: 150)));
      expect(scrobbles.nowPlaying, ['song-1', 'song-1']);
      expect(scrobbles.submissions, ['song-1', 'song-1']);
    });

    // The app's exit (#1694): save, then hand back while the app goes away.
    test(
      'a hand-back during exit keeps the place saved from the cast',
      () async {
        Future<(int?, int)> saved() async {
          final state = (await db.playQueueDao.getQueueState())!;
          return (state.currentIndex, state.positionMs ~/ 1000);
        }

        await makeLocal();
        await start();
        await handler.switchOutput(remoteDeck);
        await settle();
        // A renderer's first reports right after the switch are not taken.
        await Future<void>.delayed(const Duration(milliseconds: 1700));
        transport.emit(RemoteStarted(transport.loads.last.current.token));
        await pumpEventQueue(times: 30);
        transport.emit(const RemotePositionChanged(Duration(seconds: 42)));
        await pumpEventQueue(times: 30);
        await handler.savePlaybackNow();
        expect(await saved(), (1, 42));

        final gate = localLoadGate = Completer<void>();
        final back = handler.switchOutput(null, play: false);
        await pumpEventQueue(times: 30);
        expect(localDecks.last.loadGate, isNull, reason: 'the reload is held');
        expect(handler.debugActivePlayer, same(localDecks.last));
        // macOS can ask again while the local reload still runs.
        await handler.savePlaybackNow();
        expect(await saved(), (1, 42));

        gate.complete();
        await back;
        await settle();
        await handler.savePlaybackNow();
        expect(await saved(), (1, 42));
      },
    );

    test(
      'a switch during a pending load loads once and lands remote',
      () async {
        await makeLocal();
        final gate = Completer<void>();
        final entered = Completer<void>();
        localDecks.first
          ..loadGate = gate
          ..loadEntered = entered;
        final replace = handler.replaceQueue(
          ['song-0', 'song-1', 'song-2'],
          startIndex: 1,
          expandMatchFlows: false,
        );
        await entered.future;
        final switched = handler.switchOutput(remoteDeck);
        await pumpEventQueue(times: 10);
        expect(decks, isEmpty, reason: 'waits behind the load');
        gate.complete();
        await replace;
        await switched;
        await settle();
        expect(handler.debugActivePlayer, same(decks.single));
        expect(handler.currentMediaItem?.id, 'song-1');
        expect(handler.queue.value, hasLength(3));
        expect(transport.loads, hasLength(1));
      },
    );

    test('a replace that cancels a waiting switch does not lose it', () async {
      await makeLocal();
      await start();
      final gate = Completer<void>();
      final entered = Completer<void>();
      active()
        ..loadGate = gate
        ..loadEntered = entered;
      final first = handler.replaceQueue(
        ['song-0', 'song-1'],
        startIndex: 0,
        expandMatchFlows: false,
      );
      await entered.future;
      final switched = handler.switchOutput(remoteDeck);
      final second = handler.replaceQueue(
        ['song-2', 'song-1'],
        startIndex: 0,
        expandMatchFlows: false,
      );
      gate.complete();
      await Future.wait([first, second, switched]);
      await settle();
      expect(handler.debugActivePlayer.isRemote, isTrue);
      expect(handler.currentMediaItem?.id, 'song-2');
    });
    test('a factory that throws leaves the old deck playing', () async {
      await makeLocal();
      await start();
      await handler.setVolume(0.6);
      final before = active();
      final locals = localDecks.length;
      await expectLater(
        handler.switchOutput(() => throw StateError('no renderer')),
        throwsStateError,
      );
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer, same(before));
      expect(before.disposed, isFalse);
      expect(before.playing, isTrue);
      expect(before.volume, closeTo(0.6, 0.001));
      expect(handler.playbackState.value.playing, isTrue);
      expect(handler.currentMediaItem?.id, 'song-1');
      expect(handler.queue.value, hasLength(3));
      expect(localDecks, hasLength(locals));
      // The failed output was not kept: a rebuild stays local.
      await handler.debugRecoverPlayersFromTimeout();
      expect(handler.debugActivePlayer.isRemote, isFalse);
    });

    test('a local deck that cannot be built keeps the remote deck', () async {
      await makeLocal();
      await start();
      await handler.switchOutput(remoteDeck);
      final remote = decks.single;
      localBuildFails = true;
      await expectLater(handler.switchOutput(null), throwsStateError);
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer, same(remote));
      expect(remote.abandoned, isFalse);
      localBuildFails = false;
      await handler.switchOutput(null);
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer.isRemote, isFalse);
      expect(remote.abandoned, isTrue);
    });

    test('timeout recovery abandons the old remote deck first', () async {
      await makeLocal();
      await start();
      final sawAbandoned = <bool?>[];
      await handler.switchOutput(() {
        sawAbandoned.add(decks.isEmpty ? null : decks.last.abandoned);
        return remoteDeck();
      });
      final old = decks.single;
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue(times: 30);
      expect(sawAbandoned, [null, true]);
      expect(old.abandoned, isTrue);
      expect(handler.debugActivePlayer, same(decks.last));
    });

    Future<void> playStation() => handler.playRadioStream(
      stationId: 'fixture',
      stationName: 'Fixture',
      streamUrl: 'https://radio.example/live',
    );

    test(
      'switchOutput(remote) with a station loads one live entry, next null',
      () async {
        await makeLocal(radioAllowed: (_) => true);
        await playStation();
        await settle();
        await handler.switchOutput(remoteDeck);
        await settle();
        expect(handler.debugActivePlayer.isRemote, isTrue);
        expect(transport.loads, hasLength(1));
        expect(transport.loads.single.current.media.live, isTrue);
        expect(transport.loads.single.next, isNull);
        expect(handler.snapshot.isRadioMode, isTrue);
      },
    );

    test('a cast ICY title reaches handler.mediaItem while casting', () async {
      // BE-28 P3: the Navis Cast receiver push reads the merged radio MediaItem.
      await makeLocal(radioAllowed: (_) => true);
      await playStation();
      await settle();
      final titles = StreamController<String>.broadcast();
      addTearDown(titles.close);
      await handler.switchOutput(() {
        final built = RemoteNavisPlayer(
          transport,
          _map,
          icyTitles: titles.stream,
        );
        return built;
      });
      await settle();
      expect(handler.debugActivePlayer.isRemote, isTrue);
      titles.add('Cast Artist - Cast Song');
      await pumpEventQueue(times: 30);
      expect(handler.mediaItem.value?.title, 'Cast Song');
      expect(handler.mediaItem.value?.artist, 'Cast Artist');
      expect(handler.mediaItem.value?.extras?['isRadio'], isTrue);
    });

    test('switchOutput(remote) during a pending radio recovery: one live load, '
        'the retry timer does nothing', () async {
      var connected = false;
      await makeLocal(
        radioAllowed: (_) => true,
        timeouts: const NavisPlaybackTimeouts(
          radioRecovery: Duration(milliseconds: 600),
        ),
        deviceConnected: () async => connected,
      );
      await playStation();
      await settle();
      active()
        ..state = ProcessingState.completed
        ..isPlaying = true;
      active().playbackEvents.add(active().playbackEvent);
      await pumpEventQueue(times: 100);
      await handler.switchOutput(remoteDeck);
      await settle();
      expect(transport.loads, hasLength(1));
      connected = true;
      await Future<void>.delayed(const Duration(milliseconds: 900));
      await settle();
      expect(transport.loads, hasLength(1));
      expect(handler.debugActivePlayer.isRemote, isTrue);
    });

    test('a station started on a remote deck stays on the receiver', () async {
      await makeLocal(radioAllowed: (_) => true);
      await start();
      await handler.switchOutput(remoteDeck);
      await playStation();
      await settle();
      expect(handler.debugActivePlayer.isRemote, isTrue);
      expect(transport.loads.last.current.media.live, isTrue);
      expect(handler.snapshot.isRadioMode, isTrue);
    });

    test(
      'a live entry never completes: no radio recovery on the deck',
      () async {
        await makeLocal(radioAllowed: (_) => true);
        await start();
        await handler.switchOutput(remoteDeck);
        await playStation();
        await settle();
        final loads = transport.loads.length;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await settle();
        expect(transport.loads, hasLength(loads));
        expect(handler.snapshot.isRadioMode, isTrue);
      },
    );

    test(
      'switchOutput(null, play: false) during a station opens no local source',
      () async {
        await makeLocal(radioAllowed: (_) => true);
        await start();
        await handler.switchOutput(remoteDeck);
        await playStation();
        await settle();
        await handler.switchOutput(null, play: false);
        await settle();
        expect(handler.debugActivePlayer.isRemote, isFalse);
        expect(active().audioSources, isEmpty);
        expect(handler.snapshot.isRadioMode, isTrue);
      },
    );

    test('play() after that hand-back loads the station once', () async {
      await makeLocal(radioAllowed: (_) => true);
      await start();
      await handler.switchOutput(remoteDeck);
      await playStation();
      await settle();
      await handler.switchOutput(null, play: false);
      await settle();
      await handler.play();
      await settle();
      expect(active().audioSources, hasLength(1));
      expect(handler.snapshot.isRadioMode, isTrue);
    });

    test(
      'station then replaceQueue songs on the remote deck: songs load on the '
      'receiver, isRadioMode false',
      () async {
        await makeLocal(radioAllowed: (_) => true);
        await start();
        await handler.switchOutput(remoteDeck);
        await playStation();
        await settle();
        await handler.replaceQueue(['song-0', 'song-1'], startIndex: 0);
        await settle();
        expect(handler.debugActivePlayer.isRemote, isTrue);
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(transport.loads.last.current.media.live, isFalse);
      },
    );

    test(
      'a replace made during a station switch beats the station load',
      () async {
        await makeLocal(radioAllowed: (_) => true);
        await playStation();
        await settle();
        Future<void>? replace;
        await handler.switchOutput(() {
          replace = handler.replaceQueue(
            ['song-2', 'song-0'],
            startIndex: 0,
            expandMatchFlows: false,
          );
          return remoteDeck();
        });
        await replace;
        await settle();
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(handler.currentMediaItem?.id, 'song-2');
        expect(
          transport.loads,
          hasLength(1),
          reason: 'only the replace loaded',
        );
        expect(transport.loads.single.current.media.live, isFalse);
      },
    );

    test('a replace made while the hand-back loads the station wins', () async {
      final gate = Completer<void>();
      var built = 0;
      await make(
        radioAllowed: (_) => true,
        build: () {
          final deck = ControllableAudioPlayer()..simulateProgress = true;
          if (++built == 2) deck.loadGate = gate;
          localDecks.add(deck);
          return deck;
        },
      );
      await playStation();
      await settle();
      await handler.switchOutput(remoteDeck);
      await settle();
      final back = handler.switchOutput(null, play: true);
      await pumpEventQueue(times: 50);
      final replace = handler.replaceQueue(
        ['song-2'],
        startIndex: 0,
        expandMatchFlows: false,
      );
      gate.complete();
      await Future.wait([back, replace]);
      await settle();
      expect(handler.snapshot.isRadioMode, isFalse);
      expect(handler.currentMediaItem?.id, 'song-2');
      expect(active().playing, isTrue);
      expect(active().audioSources, hasLength(1), reason: 'only the replace');
    });

    test('a replace made during the switch beats its stale reload', () async {
      await makeLocal();
      await start();
      Future<void>? replace;
      await handler.switchOutput(() {
        replace = handler.replaceQueue(
          ['song-2', 'song-0'],
          startIndex: 0,
          expandMatchFlows: false,
        );
        return remoteDeck();
      });
      await replace;
      await settle();
      expect(handler.debugActivePlayer, same(decks.single));
      expect(handler.currentMediaItem?.id, 'song-2');
      // Only the replace loaded: the switch's reload of song-1 was skipped.
      expect(transport.loads, hasLength(1));
    });

    test('a reload failure surfaces from the switch', () async {
      await makeLocal();
      await start();
      await expectLater(
        handler.switchOutput(() => _RefusingDeck(transport)),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'refused'),
        ),
      );
      expect(handler.debugActivePlayer.isRemote, isTrue);
    });

    test(
      'a recovery that fails before the slot disposes the new deck',
      () async {
        await makeLocal();
        await start();
        await handler.switchOutput(remoteDeck);
        final old = decks.single..throwOnAbandon = true;
        addTearDown(() => old.throwOnAbandon = false);
        final unused = _Deck(transport);
        await expectLater(handler.switchOutput(() => unused), throwsStateError);
        await pumpEventQueue(times: 30);
        expect(unused.disposed, isTrue);
        expect(handler.debugActivePlayer, same(old));
      },
    );

    test('a recovery that fails after the slot keeps the new output', () async {
      var crossfadeFails = false;
      await makeLocal(
        crossfade: true,
        crossfadeBuild: () {
          if (crossfadeFails) throw StateError('no crossfade deck');
          return ControllableAudioPlayer();
        },
      );
      await start();
      await handler.switchOutput(remoteDeck);
      crossfadeFails = true;
      await expectLater(handler.switchOutput(null), throwsStateError);
      expect(handler.debugActivePlayer.isRemote, isFalse);
      // A later rebuild must follow the active (local) deck, not the old
      // remote output.
      crossfadeFails = false;
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue(times: 30);
      expect(handler.debugActivePlayer.isRemote, isFalse);
    });

    test('a switch resets the interrupted transport generation', () async {
      await makeLocal();
      await start();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      addTearDown(session.close);
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      await pumpEventQueue();
      expect(handler.debugInterruptedTransportGeneration, isNotNull);
      await handler.switchOutput(remoteDeck);
      expect(handler.debugInterruptedTransportGeneration, isNull);
    });

    test('switching to local while local changes nothing', () async {
      await makeLocal();
      await start();
      final before = active();
      final locals = localDecks.length;
      await handler.switchOutput(null);
      expect(handler.debugActivePlayer, same(before));
      expect(localDecks, hasLength(locals));
      expect(before.disposed, isFalse);
    });
  });

  group('remote volume keys', () {
    final seen = <AndroidPlaybackInfo>[];
    StreamSubscription<AndroidPlaybackInfo>? sub;
    final sets = <int>[];
    final adjusts = <int>[];

    RemoteVolume remote(int volume) =>
        (volume: volume, onSet: sets.add, onAdjust: adjusts.add);

    RemoteAndroidPlaybackInfo info(int volume) => RemoteAndroidPlaybackInfo(
      volumeControlType: AndroidVolumeControlType.absolute,
      maxVolume: 100,
      volume: volume,
    );

    setUp(() async {
      seen.clear();
      sets.clear();
      adjusts.clear();
      await make();
      sub = handler.androidPlaybackInfo.listen(seen.add);
    });
    tearDown(() => sub?.cancel());

    test('a remote volume reports absolute, 0 to 100', () async {
      handler.setRemoteVolume(remote(40));
      await pumpEventQueue();
      expect(seen, [info(40)]);
    });

    test('the same volume twice emits once, a new one emits again', () async {
      handler.setRemoteVolume(remote(40));
      handler.setRemoteVolume(remote(40));
      handler.setRemoteVolume(remote(55));
      await pumpEventQueue();
      expect(seen, [info(40), info(55)]);
    });

    test(
      'null after a remote reports local; null alone emits nothing',
      () async {
        handler.setRemoteVolume(null);
        await pumpEventQueue();
        expect(seen, isEmpty);
        handler.setRemoteVolume(remote(40));
        handler.setRemoteVolume(null);
        handler.setRemoteVolume(null);
        await pumpEventQueue();
        expect(seen, [info(40), isA<LocalAndroidPlaybackInfo>()]);
      },
    );

    test(
      'a session coming back from idle gets the remote info again',
      () async {
        void state(AudioProcessingState p) => handler.playbackState.add(
          handler.playbackState.value.copyWith(processingState: p),
        );
        handler.setRemoteVolume(remote(40));
        state(AudioProcessingState.ready);
        state(AudioProcessingState.buffering);
        await pumpEventQueue();
        // Idle to active re-sends (the service may have been down); the
        // active changes in between do not.
        expect(seen, [info(40), info(40)]);
        state(AudioProcessingState.idle);
        state(AudioProcessingState.ready);
        await pumpEventQueue();
        expect(seen, [info(40), info(40), info(40)]);
        handler.setRemoteVolume(null);
        state(AudioProcessingState.idle);
        state(AudioProcessingState.ready);
        await pumpEventQueue();
        expect(seen.last, isA<LocalAndroidPlaybackInfo>());
        expect(seen.length, 4);
      },
    );

    test('player recovery keeps the remote info re-send alive', () async {
      void state(AudioProcessingState p) => handler.playbackState.add(
        handler.playbackState.value.copyWith(processingState: p),
      );
      handler.setRemoteVolume(remote(40));
      await handler.debugRecoverPlayersFromTimeout();
      await pumpEventQueue();
      final before = seen.whereType<RemoteAndroidPlaybackInfo>().length;
      state(AudioProcessingState.idle);
      state(AudioProcessingState.ready);
      await pumpEventQueue();
      expect(seen.whereType<RemoteAndroidPlaybackInfo>().length, before + 1);
    });

    test(
      'keys reach the callbacks: set, raise and lower; same is ignored',
      () async {
        handler.setRemoteVolume(remote(40));
        await handler.androidSetRemoteVolume(70);
        await handler.androidAdjustRemoteVolume(AndroidVolumeDirection.raise);
        await handler.androidAdjustRemoteVolume(AndroidVolumeDirection.lower);
        await handler.androidAdjustRemoteVolume(AndroidVolumeDirection.same);
        expect(sets, [70]);
        expect(adjusts, [1, -1]);
      },
    );

    test('keys after a hand-back or without a remote do nothing', () async {
      await handler.androidSetRemoteVolume(70);
      await handler.androidAdjustRemoteVolume(AndroidVolumeDirection.raise);
      handler.setRemoteVolume(remote(40));
      handler.setRemoteVolume(null);
      await handler.androidSetRemoteVolume(70);
      await handler.androidAdjustRemoteVolume(AndroidVolumeDirection.raise);
      expect(sets, isEmpty);
      expect(adjusts, isEmpty);
    });
  });
}
