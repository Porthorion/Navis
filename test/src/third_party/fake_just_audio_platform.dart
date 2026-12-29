import 'dart:async';

import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;

/// A just_audio platform that plays nothing: the test sends its events.
class FakeJustAudioPlatform extends platform.JustAudioPlatform {
  late FakeNativePlayer player;
  int initializations = 0;

  /// While set, closing a native player waits for it. [closing] completes when
  /// the close begins.
  Completer<void>? disposeGate;
  Completer<void>? closing;

  /// Runs with every new native player, before just_audio uses it.
  void Function(FakeNativePlayer player)? onInit;

  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async {
    initializations++;
    player = FakeNativePlayer(request.id);
    onInit?.call(player);
    return player;
  }

  @override
  Future<platform.DisposeAllPlayersResponse> disposeAllPlayers(
    platform.DisposeAllPlayersRequest request,
  ) async => platform.DisposeAllPlayersResponse();

  @override
  Future<platform.DisposePlayerResponse> disposePlayer(
    platform.DisposePlayerRequest request,
  ) async {
    if (closing case final c? when !c.isCompleted) c.complete();
    await disposeGate?.future;
    return platform.DisposePlayerResponse();
  }
}

class FakeNativePlayer extends platform.AudioPlayerPlatform {
  new(super.id);

  /// While set, `concatenatingInsertAll` waits for it: the window in which
  /// the platform has not applied a playlist edit yet.
  Completer<void>? insertGate;

  /// Runs when a playlist edit reaches the platform, before its result: the
  /// place for the events a native player sends around it.
  Future<void> Function(Object request)? onEdit;
  final loads = <platform.LoadRequest>[];

  /// The play and pause requests, in the order they came.
  final transport = <String>[];
  final seeks = <platform.SeekRequest>[];
  final _events = StreamController<platform.PlaybackEventMessage>.broadcast();
  var _index = 0;

  @override
  Stream<platform.PlaybackEventMessage> get playbackEventMessageStream =>
      _events.stream;

  void emit({
    Duration position = Duration.zero,
    Duration buffered = Duration.zero,
    Duration? duration,
    int? index,
    int? errorCode,
    DateTime? at,
    platform.ProcessingStateMessage state =
        platform.ProcessingStateMessage.ready,
  }) {
    _index = index ?? _index;
    _events.add(
      platform.PlaybackEventMessage(
        processingState: state,
        updateTime: at ?? DateTime.now(),
        updatePosition: position,
        bufferedPosition: buffered,
        duration: duration,
        icyMetadata: null,
        currentIndex: _index,
        androidAudioSessionId: null,
        errorCode: errorCode,
      ),
    );
  }

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) async {
    loads.add(request);
    _index = request.initialIndex ?? 0;
    emit(position: request.initialPosition ?? Duration.zero);
    return platform.LoadResponse(duration: null);
  }

  @override
  Future<platform.ConcatenatingInsertAllResponse> concatenatingInsertAll(
    platform.ConcatenatingInsertAllRequest request,
  ) async {
    await insertGate?.future;
    await onEdit?.call(request);
    return platform.ConcatenatingInsertAllResponse();
  }

  @override
  Future<platform.ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    platform.ConcatenatingRemoveRangeRequest request,
  ) async {
    await onEdit?.call(request);
    return platform.ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<platform.ConcatenatingMoveResponse> concatenatingMove(
    platform.ConcatenatingMoveRequest request,
  ) async {
    await onEdit?.call(request);
    return platform.ConcatenatingMoveResponse();
  }

  @override
  Future<platform.SetShuffleOrderResponse> setShuffleOrder(
    platform.SetShuffleOrderRequest request,
  ) async => platform.SetShuffleOrderResponse();

  @override
  Future<platform.SeekResponse> seek(platform.SeekRequest request) async {
    seeks.add(request);
    return platform.SeekResponse();
  }

  @override
  Future<platform.PlayResponse> play(platform.PlayRequest request) async {
    transport.add('play');
    return platform.PlayResponse();
  }

  @override
  Future<platform.PauseResponse> pause(platform.PauseRequest request) async {
    transport.add('pause');
    return platform.PauseResponse();
  }

  @override
  Future<platform.SetVolumeResponse> setVolume(
    platform.SetVolumeRequest request,
  ) async => platform.SetVolumeResponse();

  @override
  Future<platform.SetSpeedResponse> setSpeed(
    platform.SetSpeedRequest request,
  ) async => platform.SetSpeedResponse();

  @override
  Future<platform.SetLoopModeResponse> setLoopMode(
    platform.SetLoopModeRequest request,
  ) async => platform.SetLoopModeResponse();

  @override
  Future<platform.SetShuffleModeResponse> setShuffleMode(
    platform.SetShuffleModeRequest request,
  ) async => platform.SetShuffleModeResponse();
}
