import 'dart:async';
import 'dart:io';

import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/utils/constants.dart';

import 'navis_audio_handler_navigation_harness.dart'
    show ControllableAudioPlayer, createHandler, fade, until;

/// Scripts what the "native side" of a player under test reports, so the
/// handler-consumed semantics can be checked without a real backend.
class NavisPlayerScript {
  NavisPlayerScript({required this.emit, required this.failNextLoad});

  /// Reports a playback event as the backend would.
  final void Function({
    int? index,
    ProcessingState state,
    Duration position,
    Duration? duration,
  })
  emit;

  /// Makes the next load fail with a backend error.
  final void Function() failNextLoad;
}

// The `id` query is the song identity the handler harness's fake deck reads.
UriAudioSource _song(String name) =>
    AudioSource.uri(Uri.parse('https://music.example.invalid/$name?id=$name'));

/// What `NavisAudioHandler` relies on from any [NavisPlayer]. Run it against
/// every implementation: [create] builds a fresh idle player; [script] drives
/// backend events and is null where an implementation has no scriptable
/// backend (its scripted cases are then skipped with a reason).
/// [cannotHonour] maps an idle-case name to why this implementation cannot
/// honour it; that case is skipped with the reason, never faked. [remote]
/// enables the cases only a Dart-side window can run.
void navisPlayerContract(
  NavisPlayer Function() create, {
  NavisPlayerScript Function()? script,
  Map<String, String> cannotHonour = const {},
  bool remote = false,
}) {
  late NavisPlayer player;
  setUp(() => player = create());

  group('idle player (no source loaded)', () {
    test('initial getters', () {
      expect(player.sequence, isEmpty);
      expect(player.audioSources, isEmpty);
      expect(player.currentIndex, isNull);
      expect(player.playing, isFalse);
      expect(player.processingState, ProcessingState.idle);
      expect(player.position, Duration.zero);
      expect(player.bufferedPosition, Duration.zero);
      expect(player.volume, 1.0);
      expect(player.speed, 1.0);
      expect(player.pitch, 1.0);
      expect(player.loopMode, LoopMode.off);
      expect(player.shuffleModeEnabled, isFalse);
      expect(player.effectiveIndices, isEmpty);
      expect(player.icyMetadata, isNull);
      expect(player.playbackEvent.processingState, ProcessingState.idle);
    });

    test('duration is unknown before load', skip: cannotHonour['duration'], () {
      expect(player.duration, isNull);
    });

    test('createPositionStream shows no progress before load', () async {
      final seen = <Duration>[];
      final sub = player.createPositionStream().listen(seen.add);
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await sub.cancel();
      expect(seen, everyElement(Duration.zero));
    });

    test('dispose is idempotent', () async {
      await player.dispose();
      await player.dispose();
    });
  });

  group('scripted backend', () {
    final s = script;
    final skip = s == null
        ? 'this implementation has no scriptable backend'
        : null;
    late NavisPlayerScript native;
    setUp(() {
      if (s != null) native = s();
    });

    test(
      'playlist edits are reflected in sequence and audioSources',
      skip: skip,
      () async {
        final a = _song('a');
        final b = _song('b');
        final c = _song('c');
        final d = _song('d');
        await player.setAudioSources([a, b]);
        await player.insertAudioSources(1, [c]);
        expect(player.audioSources, [a, c, b]);
        await player.addAudioSources([d]);
        await player.moveAudioSource(0, 2);
        expect(player.audioSources, [c, b, a, d]);
        await player.removeAudioSourceAt(0);
        await player.removeAudioSourceRange(1, 2);
        expect(player.audioSources, [b, d]);
        expect(player.sequence.map((e) => e.tag), everyElement(isNull));
        expect(player.sequence, hasLength(2));
        expect(identical(player.audioSources.first, b), isTrue);
      },
    );

    test(
      'auto-advance: index change reaches currentIndexStream and the '
      'discontinuity stream, in that order',
      skip: skip,
      () async {
        await player.setAudioSources([_song('a'), _song('b')]);
        final order = <String>[];
        final sub1 = player.currentIndexStream.listen(
          (i) => order.add('index:$i'),
        );
        final sub2 = player.positionDiscontinuityStream.listen(
          (d) => order.add('discontinuity:${d.reason.name}'),
        );
        native.emit(
          index: 0,
          state: ProcessingState.ready,
          position: const Duration(seconds: 99),
        );
        await Future<void>.delayed(Duration.zero);
        order.clear();
        native.emit(
          index: 1,
          state: ProcessingState.ready,
          position: const Duration(milliseconds: 20),
        );
        await Future<void>.delayed(Duration.zero);
        await sub1.cancel();
        await sub2.cancel();
        expect(player.currentIndex, 1);
        expect(
          order,
          containsAllInOrder(['discontinuity:autoAdvance', 'index:1']),
          reason: 'the handler reads currentIndex when the discontinuity fires',
        );
      },
    );

    test(
      'LoopMode.one wrap is reported as an auto-advance discontinuity',
      skip: skip,
      () async {
        await player.setAudioSources([_song('a')]);
        await player.setLoopMode(LoopMode.one);
        native.emit(
          index: 0,
          state: ProcessingState.ready,
          position: const Duration(seconds: 200),
        );
        await Future<void>.delayed(Duration.zero);
        final reasons = <PositionDiscontinuityReason>[];
        final sub = player.positionDiscontinuityStream.listen(
          (d) => reasons.add(d.reason),
        );
        native.emit(
          index: 0,
          state: ProcessingState.ready,
          position: const Duration(milliseconds: 10),
        );
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        expect(reasons, [PositionDiscontinuityReason.autoAdvance]);
        expect(player.currentIndex, 0);
      },
    );

    test(
      'end of the last item reports completed and keeps playing set',
      skip: skip,
      () async {
        await player.setAudioSources([_song('a'), _song('b')]);
        native.emit(index: 1, state: ProcessingState.ready);
        await Future<void>.delayed(Duration.zero);
        // play() completes only when playback pauses, so it is not awaited.
        unawaited(player.play());
        await Future<void>.delayed(Duration.zero);
        expect(player.playing, isTrue);
        native.emit(
          index: 1,
          state: ProcessingState.completed,
          position: const Duration(minutes: 3),
        );
        await Future<void>.delayed(Duration.zero);
        expect(player.processingState, ProcessingState.completed);
        expect(player.playing, isTrue);
        expect(player.currentIndex, 1);
        expect(player.sequence, hasLength(2));
      },
    );

    test(
      'a failed setAudioSources throws and leaves a consistent state',
      skip: skip,
      () async {
        native.failNextLoad();
        await expectLater(
          player.setAudioSources([_song('a'), _song('b')]),
          throwsA(anything),
        );
        expect(player.processingState, isNot(ProcessingState.ready));
        expect(
          player.currentIndex == null ||
              player.currentIndex! < player.sequence.length,
          isTrue,
        );
        // The player stays usable for the handler's retry.
        await player.setAudioSources([_song('c')]);
        expect(player.audioSources, hasLength(1));
      },
    );
  });

  group('phase-3 remote only', () {
    test(
      'currentIndex after insert/remove/move before, at and after the current '
      'item',
      skip: remote
          ? null
          : 'local indices are shifted by the native backend (ExoPlayer/'
                'AVPlayer/libmpv); there is no headless backend to assert it '
                'on, so only a remote player (which emulates the window in '
                'Dart) can run it',
      () async {
        final s = [for (final n in 'abcde'.split('')) _song(n)];
        await player.setAudioSources(s, initialIndex: 2);
        expect(player.currentIndex, 2);
        Object current() => player.audioSources[player.currentIndex!];
        await player.insertAudioSources(0, [_song('x')]); // before
        expect(player.currentIndex, 3);
        await player.insertAudioSources(4, [_song('y')]); // after
        expect(player.currentIndex, 3);
        await player.insertAudioSources(3, [_song('z')]); // at: current shifts
        expect(player.currentIndex, 4);
        expect(identical(current(), s[2]), isTrue);
        await player.removeAudioSourceAt(0); // before
        expect(player.currentIndex, 3);
        await player.removeAudioSourceAt(5); // after
        expect(player.currentIndex, 3);
        expect(identical(current(), s[2]), isTrue);
        await player.moveAudioSource(3, 0); // the current item follows
        expect(player.currentIndex, 0);
        await player.moveAudioSource(2, 0); // from after to before
        expect(player.currentIndex, 1);
        await player.moveAudioSource(0, 3); // from before to after
        expect(player.currentIndex, 0);
        expect(identical(current(), s[2]), isTrue);
        await player.removeAudioSourceRange(0, 1); // the current item itself
        expect(player.currentIndex, 0);
        expect(identical(current(), s[2]), isFalse);
      },
    );
  });
}

class _Native extends platform.JustAudioPlatform {
  late _NativePlayer player;
  bool failLoad = false;

  /// Loads that fail as a dead source does.
  int failLoads = 0;

  /// Loads, plays and volumes, as `what#player`.
  final players = <_NativePlayer>[];
  final log = <String>[];

  /// The ReplayGain levels of each load's sources.
  final loadedGains = <List<double?>>[];

  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async {
    player = _NativePlayer(request.id, this, players.length);
    players.add(player);
    return player;
  }

  @override
  Future<platform.DisposeAllPlayersResponse> disposeAllPlayers(
    platform.DisposeAllPlayersRequest request,
  ) async => platform.DisposeAllPlayersResponse();

  @override
  Future<platform.DisposePlayerResponse> disposePlayer(
    platform.DisposePlayerRequest request,
  ) async => platform.DisposePlayerResponse();
}

class _NativePlayer extends platform.AudioPlayerPlatform {
  _NativePlayer(super.id, this._owner, this.number);
  final _Native _owner;
  final int number;
  final events = StreamController<platform.PlaybackEventMessage>.broadcast();

  @override
  Stream<platform.PlaybackEventMessage> get playbackEventMessageStream =>
      events.stream;

  void emit(
    int? index,
    ProcessingState state,
    Duration position,
    Duration? duration,
  ) => events.add(
    platform.PlaybackEventMessage(
      processingState: platform.ProcessingStateMessage.values[state.index],
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: position,
      duration: duration,
      icyMetadata: null,
      currentIndex: index,
      androidAudioSessionId: null,
    ),
  );

  int? _index;

  /// AudioPlayer.java's error: one event that leaves the player idle.
  void fail() => events.add(
    platform.PlaybackEventMessage(
      processingState: platform.ProcessingStateMessage.idle,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: null,
      icyMetadata: null,
      currentIndex: _index,
      androidAudioSessionId: null,
      errorCode: 2000,
      errorMessage: 'Source error',
    ),
  );

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) async {
    _owner.log.add('load#$number@${request.initialIndex}');
    final queue =
        request.audioSourceMessage as platform.ConcatenatingAudioSourceMessage;
    _owner.loadedGains.add([
      for (final source in queue.children)
        if (source is platform.UriAudioSourceMessage) source.replayGainDb,
    ]);
    // As AudioPlayer.java: buffering first, the result a turn later.
    _index = request.initialIndex ?? 0;
    emit(_index, ProcessingState.loading, Duration.zero, null);
    await Future<void>.delayed(Duration.zero);
    if (_owner.failLoads > 0) {
      _owner.failLoads--;
      fail();
      throw PlatformException(code: '2000', message: 'Source error');
    }
    if (_owner.failLoad) {
      _owner.failLoad = false;
      throw PlatformException(code: '0', message: 'source error');
    }
    emit(request.initialIndex ?? 0, ProcessingState.ready, Duration.zero, null);
    return platform.LoadResponse(duration: null);
  }

  @override
  Future<platform.PlayResponse> play(platform.PlayRequest request) async {
    _owner.log.add('play#$number');
    return platform.PlayResponse();
  }

  @override
  Future<platform.PauseResponse> pause(platform.PauseRequest request) async =>
      platform.PauseResponse();

  @override
  Future<platform.ConcatenatingInsertAllResponse> concatenatingInsertAll(
    platform.ConcatenatingInsertAllRequest request,
  ) async => platform.ConcatenatingInsertAllResponse();

  @override
  Future<platform.ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    platform.ConcatenatingRemoveRangeRequest request,
  ) async => platform.ConcatenatingRemoveRangeResponse();

  @override
  Future<platform.ConcatenatingMoveResponse> concatenatingMove(
    platform.ConcatenatingMoveRequest request,
  ) async => platform.ConcatenatingMoveResponse();

  @override
  Future<platform.SetLoopModeResponse> setLoopMode(
    platform.SetLoopModeRequest request,
  ) async => platform.SetLoopModeResponse();

  @override
  Future<platform.SetVolumeResponse> setVolume(
    platform.SetVolumeRequest request,
  ) async {
    _owner.log.add('vol#$number=${request.volume}');
    return platform.SetVolumeResponse();
  }

  @override
  Future<platform.SeekResponse> seek(platform.SeekRequest request) async =>
      platform.SeekResponse();

  @override
  Future<platform.SetPitchResponse> setPitch(
    platform.SetPitchRequest request,
  ) async => platform.SetPitchResponse();

  @override
  Future<platform.SetSpeedResponse> setSpeed(
    platform.SetSpeedRequest request,
  ) async => platform.SetSpeedResponse();

  @override
  Future<platform.SetShuffleModeResponse> setShuffleMode(
    platform.SetShuffleModeRequest request,
  ) async => platform.SetShuffleModeResponse();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalNavisPlayer', () {
    test('is both an AudioPlayer and a NavisPlayer', () {
      final player = LocalNavisPlayer(activateAudioSession: (_) async => true);
      addTearDown(player.dispose);
      expect(player, isA<AudioPlayer>());
      expect(player, isA<NavisPlayer>());
    });

    test('buildBaseAudioPlayer builds it with today\'s request policy', () {
      final mobile = NavisAudioHandler.buildBaseAudioPlayer(desktop: false);
      addTearDown(mobile.dispose);
      expect(mobile, isA<LocalNavisPlayer>());
      expect(mobile.useProxyForRequestHeaders, isTrue);
      expect(mobile.userAgent, AppConstants.userAgent);
      final desktop = NavisAudioHandler.buildBaseAudioPlayer(desktop: true);
      addTearDown(desktop.dispose);
      expect(desktop, isA<LocalNavisPlayer>());
      expect(desktop.useProxyForRequestHeaders, isFalse);
      expect(desktop.userAgent, 'Navis Desktop');
    });

    group('contract', () {
      late _Native native;
      setUp(() {
        native = _Native();
        final previous = platform.JustAudioPlatform.instance;
        platform.JustAudioPlatform.instance = native;
        addTearDown(() => platform.JustAudioPlatform.instance = previous);
      });

      navisPlayerContract(
        () {
          final player = LocalNavisPlayer(
            activateAudioSession: (_) async => true,
          );
          addTearDown(player.dispose);
          return player;
        },
        script: () => NavisPlayerScript(
          emit: ({
            int? index,
            ProcessingState state = ProcessingState.ready,
            Duration position = Duration.zero,
            Duration? duration,
          }) => native.player.emit(index, state, position, duration),
          failNextLoad: () => native.failLoad = true,
        ),
      );
    });

    // just_audio turns an errored player into an idle shell that keeps its
    // sequence; only a real deck over a platform shows it (#1458).
    group('idle cross-fade deck', () {
      late _Native native;
      setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());
      setUp(() {
        native = _Native();
        final previous = platform.JustAudioPlatform.instance;
        platform.JustAudioPlatform.instance = native;
        addTearDown(() => platform.JustAudioPlatform.instance = previous);
      });

      Future<(NavisAudioHandler, ControllableAudioPlayer)> fading({
        String Function()? replayGainMode,
      }) async {
        final directory = await Directory.systemTemp.createTemp('navis-idle-');
        final (handler, player, database) = await createHandler(
          directory,
          4,
          crossfade: true,
          crossfadeDeckFactory: () =>
              LocalNavisPlayer(activateAudioSession: (_) async => true),
          replayGainInPipeline: replayGainMode == null ? null : true,
          readReplayGainMode: replayGainMode,
          equalizerCapabilities: replayGainMode == null
              ? null
              : EqCapabilities.available,
          seed: (db) async {
            await db
                .update(db.songsTable)
                .write(
                  const SongsTableCompanion(replayGainTrackGain: Value(-10)),
                );
          },
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await handler.replaceQueue([
          for (var i = 0; i < 4; i++) 'song-$i',
        ], expandMatchFlows: false);
        return (handler, player);
      }

      Future<void> expectPreloadedNextFade(
        NavisAudioHandler handler,
        ControllableAudioPlayer player,
      ) async {
        native.log.clear();
        player.moveTo(1);
        await pumpEventQueue();
        await handler.debugStartCrossfade();
        final deck = handler.debugInactiveDeck!;
        expect(deck.processingState, ProcessingState.ready);
        expect(deck.currentIndex, 2);
        // The platform play is not awaited by the fade start.
        await until(() => native.log.any((l) => l.startsWith('play')));
        final load = native.log.indexWhere((l) => l.startsWith('load'));
        final play = native.log.indexWhere((l) => l.startsWith('play'));
        expect(load, greaterThanOrEqualTo(0));
        expect(load, lessThan(play), reason: '${native.log}');
        expect(
          native.log.take(load).lastWhere((l) => l.startsWith('vol')),
          endsWith('=0.0'),
          reason: '${native.log}',
        );
      }

      test(
        'a deck that failed mid-fade is loaded before the next one',
        () async {
          final (handler, player) = await fading();
          await handler.debugStartCrossfade();
          await until(() => native.log.any((l) => l.startsWith('play')));
          native.players.last.fail();
          await pumpEventQueue();
          await handler.pause(); // ends the fade without its fallback timer
          await handler.play();
          expect(fade(handler)['active'], isFalse);
          await expectPreloadedNextFade(handler, player);
        },
      );

      test('the reload carries ReplayGain turned on since the error', () async {
        var mode = 'off';
        final (handler, player) = await fading(replayGainMode: () => mode);
        await handler.debugStartCrossfade();
        await until(() => native.log.any((l) => l.startsWith('play')));
        native.players.last.fail();
        await pumpEventQueue();
        await handler.pause();
        await handler.play();
        mode = 'track';
        await handler.applyRuntimeSettings();
        await pumpEventQueue();
        native.loadedGains.clear();
        await expectPreloadedNextFade(handler, player);
        expect(native.loadedGains.single, everyElement(-10));
      });

      test(
        'a deck whose loads failed is loaded before the next fade',
        () async {
          final (handler, player) = await fading();
          native.failLoads = 2;
          await handler.debugStartCrossfade();
          await until(() => fade(handler)['active'] == false);
          await expectPreloadedNextFade(handler, player);
        },
      );
    });

    // The handler's diagnostics reach the loopback proxy only through
    // `case LocalNavisPlayer`; any other deck reports none.
    group('handler debug paths', () {
      late _Native native;
      setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());
      setUp(() {
        native = _Native();
        final previous = platform.JustAudioPlatform.instance;
        platform.JustAudioPlatform.instance = native;
        addTearDown(() => platform.JustAudioPlatform.instance = previous);
      });

      Future<Map<String, Object?>> proxyStatus(NavisPlayer deck) async {
        final directory = await Directory.systemTemp.createTemp('navis-deck-');
        final (handler, _, database) = await createHandler(
          directory,
          1,
          deck: deck,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        return handler.collectPlaybackDiagnostics()['proxy']!
            as Map<String, Object?>;
      }

      test('a LocalNavisPlayer deck reports its real loopback proxy', () async {
        final deck = LocalNavisPlayer(activateAudioSession: (_) async => true);
        await deck.debugEnsureProxyRunning();
        final state = deck.debugProxyState;
        expect(state.running, isTrue);
        expect(await proxyStatus(deck), {'running': true, 'port': state.port});
      });

      test('any other deck reports no proxy', () async {
        expect(await proxyStatus(ControllableAudioPlayer()), {
          'running': false,
          'port': null,
        });
      });
    });
  });
}
