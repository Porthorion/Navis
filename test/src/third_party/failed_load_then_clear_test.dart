// Real just_audio on a fake platform that fails like the real ones: the error event (idle) first, then the
// load error, and a player teardown that takes a while (libmpv 1-18 ms here, ExoPlayer / AVPlayer over a channel).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late platform.JustAudioPlatform original;
  late FailingPlatform native;
  setUp(() {
    original = platform.JustAudioPlatform.instance;
    platform.JustAudioPlatform.instance = native = FailingPlatform();
  });
  tearDown(() => platform.JustAudioPlatform.instance = original);

  AudioSource song(int id) =>
      AudioSource.uri(Uri.parse('https://music.example.invalid/$id'));

  Future<AudioPlayer> failThenClear() async {
    final player = AudioPlayer(activateAudioSession: (_) async => true);
    addTearDown(player.dispose);
    native.refuse = true;
    await expectLater(
      player.setAudioSources([song(0), song(1)], initialIndex: 1),
      throwsA(isA<PlayerException>()),
    );
    // What the app does with a queue that cannot be loaded.
    await player.stop();
    await player.setAudioSources(const []);
    native.refuse = false;
    return player;
  }

  test(
    'a queue cleared right after a failed load leaves the player usable',
    () async {
      final player = await failThenClear();
      await player.setVolume(0.5);
      await player.setLoopMode(LoopMode.all);
      await player.setAudioSources([song(2)]);
      expect(player.processingState, ProcessingState.ready);
      expect(native.players.last.volume, 0.5);
    },
  );

  // The order `ControllableAudioPlayer.staleIndexOnRemove` imitates (#1851).
  for (final failed in [true, false]) {
    test('a removal in front lists the shorter sequence before the index '
        'follows, ${failed ? 'failed' : 'playing'} player', () async {
      final player = AudioPlayer(activateAudioSession: (_) async => true);
      addTearDown(player.dispose);
      await player.setAudioSources([
        for (var i = 0; i < 6; i++) song(i),
      ], initialIndex: 2);
      final seen = <String>[];
      player.currentIndexStream.listen((i) async {
        await Future<void>.value();
        if (i == null || i != player.currentIndex) return;
        final path = (player.sequence[i] as UriAudioSource).uri.path;
        seen.add('$i$path of ${player.sequence.length}');
      });
      await pumpEventQueue();
      if (failed) {
        native.players.last.emit(
          platform.ProcessingStateMessage.idle,
          index: 2,
          error: 1,
        );
      } else {
        native.edits = true;
      }
      await pumpEventQueue();
      await player.insertAudioSource(1, song(9));
      seen.clear();
      await player.removeAudioSourceAt(0);
      await pumpEventQueue();
      // Index 3 names song 3 for a moment, then song 2 again.
      expect(seen.first, '3/3 of 6');
      expect(seen.last, '2/2 of 6');
    });
  }

  // Where the handler's release of its pin reads the index (#1851).
  for (final (reported, name) in [(2, 'its row'), (3, 'a merged advance')]) {
    test('the index shows $name as soon as the removal returns', () async {
      final player = AudioPlayer(activateAudioSession: (_) async => true);
      addTearDown(player.dispose);
      await player.setAudioSources([
        for (var i = 0; i < 6; i++) song(i),
      ], initialIndex: 2);
      await pumpEventQueue();
      native
        ..edits = true
        ..removalIndex = reported;
      await player.insertAudioSource(1, song(9));
      await player.removeAudioSourceAt(0);
      expect(player.currentIndex, reported);
    });
  }

  test('the idle player still reports a seek after that clear', () async {
    final player = await failThenClear();
    await player.setAudioSources([song(2), song(3)], preload: false);
    await player.seek(const Duration(seconds: 7), index: 0);
    await pumpEventQueue();
    // The failed load left 1 here; only the idle player's event changes it.
    expect(player.currentIndex, 0);
    expect(player.position, const Duration(seconds: 7));
  });
}

class FailingPlatform extends platform.JustAudioPlatform {
  bool refuse = false;
  bool edits = false;
  int removalIndex = 2;
  Duration teardown = const Duration(milliseconds: 20);
  final players = <FailingPlayer>[];

  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async {
    final player = FailingPlayer(request.id, this);
    players.add(player);
    return player;
  }

  @override
  Future<platform.DisposePlayerResponse> disposePlayer(
    platform.DisposePlayerRequest request,
  ) async {
    await Future<void>.delayed(teardown);
    return platform.DisposePlayerResponse();
  }

  @override
  Future<platform.DisposeAllPlayersResponse> disposeAllPlayers(
    platform.DisposeAllPlayersRequest request,
  ) async => platform.DisposeAllPlayersResponse();
}

class FailingPlayer extends platform.AudioPlayerPlatform {
  FailingPlayer(super.id, this.owner);
  final FailingPlatform owner;
  final events = StreamController<platform.PlaybackEventMessage>.broadcast();
  double? volume;

  /// The songs the native playlist holds, as URIs.
  final songs = <String>[];

  static Iterable<String> _uris(List<platform.AudioSourceMessage> children) =>
      children.map((c) => (c as platform.UriAudioSourceMessage).uri);

  void emit(platform.ProcessingStateMessage state, {int? index, int? error}) =>
      events.add(
        platform.PlaybackEventMessage(
          processingState: state,
          updateTime: DateTime.now(),
          updatePosition: Duration.zero,
          bufferedPosition: Duration.zero,
          duration: const Duration(minutes: 3),
          icyMetadata: null,
          currentIndex: index,
          androidAudioSessionId: null,
          errorCode: error,
          errorMessage: error == null ? null : 'refused',
        ),
      );

  @override
  Stream<platform.PlaybackEventMessage> get playbackEventMessageStream =>
      events.stream;

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) async {
    emit(platform.ProcessingStateMessage.loading, index: request.initialIndex);
    await Future<void>.delayed(Duration.zero);
    if (owner.refuse) {
      emit(
        platform.ProcessingStateMessage.idle,
        index: request.initialIndex,
        error: 2001,
      );
      // The event and the load error are two messages on every platform.
      await Future<void>.delayed(Duration.zero);
      throw PlatformException(code: '2001', message: 'refused');
    }
    final source =
        request.audioSourceMessage as platform.ConcatenatingAudioSourceMessage;
    songs
      ..clear()
      ..addAll(_uris(source.children));
    emit(
      platform.ProcessingStateMessage.ready,
      index: request.initialIndex ?? 0,
    );
    return platform.LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<platform.ConcatenatingInsertAllResponse> concatenatingInsertAll(
    platform.ConcatenatingInsertAllRequest request,
  ) async {
    songs.insertAll(request.index, _uris(request.children));
    if (owner.edits) emit(platform.ProcessingStateMessage.ready, index: 3);
    return platform.ConcatenatingInsertAllResponse();
  }

  @override
  Future<platform.ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    platform.ConcatenatingRemoveRangeRequest request,
  ) async {
    songs.removeRange(request.startIndex, request.endIndex);
    if (owner.edits) {
      emit(platform.ProcessingStateMessage.ready, index: owner.removalIndex);
    }
    return platform.ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<platform.PlayResponse> play(platform.PlayRequest request) async =>
      platform.PlayResponse();
  @override
  Future<platform.PauseResponse> pause(platform.PauseRequest request) async =>
      platform.PauseResponse();
  @override
  Future<platform.SeekResponse> seek(platform.SeekRequest request) async =>
      platform.SeekResponse();
  @override
  Future<platform.SetVolumeResponse> setVolume(
    platform.SetVolumeRequest request,
  ) async {
    volume = request.volume;
    return platform.SetVolumeResponse();
  }

  @override
  Future<platform.SetSpeedResponse> setSpeed(
    platform.SetSpeedRequest request,
  ) async => platform.SetSpeedResponse();
  @override
  Future<platform.SetPitchResponse> setPitch(
    platform.SetPitchRequest request,
  ) async => platform.SetPitchResponse();
  @override
  Future<platform.SetSkipSilenceResponse> setSkipSilence(
    platform.SetSkipSilenceRequest request,
  ) async => platform.SetSkipSilenceResponse();
  @override
  Future<platform.SetLoopModeResponse> setLoopMode(
    platform.SetLoopModeRequest request,
  ) async => platform.SetLoopModeResponse();
  @override
  Future<platform.SetShuffleModeResponse> setShuffleMode(
    platform.SetShuffleModeRequest request,
  ) async => platform.SetShuffleModeResponse();
  @override
  Future<platform.SetShuffleOrderResponse> setShuffleOrder(
    platform.SetShuffleOrderRequest request,
  ) async => platform.SetShuffleOrderResponse();
  @override
  Future<platform.SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    platform.SetAndroidAudioAttributesRequest request,
  ) async => platform.SetAndroidAudioAttributesResponse();
}
