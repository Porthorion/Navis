// ignore_for_file: avoid_positional_boolean_parameters, signatures mirror AudioPlayer
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

/// The player surface `NavisAudioHandler` drives: a native playlist window
/// (setAudioSources/insert/add/remove/move, `currentIndex`, `sequence`,
/// `positionDiscontinuityStream` auto-advance) plus transport, volume, speed,
/// EQ and ReplayGain. Every signature is copied from just_audio's
/// [AudioPlayer], defaults included, and the just_audio value types
/// ([AudioSource], [ProcessingState], [LoopMode], [PlaybackEvent], ...) stay
/// as they are: only the player object is abstracted.
///
/// Cached-state contract: the sync getters read on hot paths (`position`,
/// `currentIndex`, `sequence`, `processingState`, `playing`,
/// `bufferedPosition`, `duration`) never await. A player serves its last known
/// state, however it learns it (native events, GENA, polling, Cast events).
///
/// The handler keeps and passes its own source objects: ReplayGain maps and
/// `MediaItem` tags are keyed by their identity, so an implementation must keep
/// them as-is in its sequence.
abstract interface class NavisPlayer {
  /// What this output can do; the handler hides what is false. Local playback
  /// supports everything, a cast renderer only what it was probed for.
  CastCapabilities get capabilities;

  /// Whether the audio plays on another device (a cast renderer).
  bool get isRemote;

  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
  Future<void> seek(Duration? position, {int? index});

  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  });
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  });
  Future<void> addAudioSources(List<AudioSource> audioSources);
  Future<void> insertAudioSources(int index, List<AudioSource> audioSources);
  Future<void> removeAudioSourceAt(int index);
  Future<void> removeAudioSourceRange(int start, int end);
  Future<void> moveAudioSource(int currentIndex, int newIndex);

  List<AudioSource> get audioSources;
  List<IndexedAudioSource> get sequence;
  int? get currentIndex;
  List<int> get effectiveIndices;

  LoopMode get loopMode;
  Future<void> setLoopMode(LoopMode mode);
  bool get shuffleModeEnabled;
  Future<void> setShuffleModeEnabled(bool enabled);

  bool get playing;
  ProcessingState get processingState;
  PlaybackEvent get playbackEvent;
  Duration get position;
  Duration get bufferedPosition;
  Duration? get duration;
  double get volume;
  double get speed;
  double get pitch;

  Stream<PlaybackEvent> get playbackEventStream;
  Stream<int?> get currentIndexStream;
  Stream<PositionDiscontinuity> get positionDiscontinuityStream;
  Stream<Duration> get bufferedPositionStream;
  Stream<LoopMode> get loopModeStream;
  Stream<bool> get shuffleModeEnabledStream;
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  });

  IcyMetadata? get icyMetadata;
  Stream<IcyMetadata?> get icyMetadataStream;

  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);
  Future<void> setPitch(double pitch);
  Future<EqualizerStateMessage> setEqualizer(
    EqualizerConfigurationMessage configuration,
  );
  Future<EqualizerStateMessage> getEqualizerState();

  /// The crossfade setting for a cast deck (null = off); a local deck fades
  /// through its own two players and ignores it.
  Future<void> setCrossfade(CrossfadeSpec? spec);
  Future<void> setReplayGainLevels({
    required Map<IndexedAudioSource, double> bySource,
    bool live = false,
  });
  Future<void> setReplayGainBoost({
    required double currentDb,
    Map<IndexedAudioSource, double> bySource = const {},
    Map<IndexedAudioSource, int> durationMsBySource = const {},
  });
}

/// How a cast deck fades one track into the next: [duration] and the setting's
/// [type] (`normal` or `smart`).
@immutable
class CrossfadeSpec {
  const new({required this.duration, required this.type});

  final Duration duration;
  final String type;
}

/// The on-device player: the vendored just_audio [AudioPlayer] itself
/// (ExoPlayer, AVPlayer, media_kit), so deck identity, defaults and the
/// position timer are untouched and nothing is forwarded.
class LocalNavisPlayer extends AudioPlayer implements NavisPlayer {
  LocalNavisPlayer({
    super.handleInterruptions,
    @visibleForTesting super.activateAudioSession,
    super.audioLoadConfiguration,
    super.audioPipeline,
    super.equalizerConfiguration,
    super.userAgent,
    super.useProxyForRequestHeaders,
  });

  @override
  CastCapabilities get capabilities => const CastCapabilities.local();

  @override
  bool get isRemote => false;

  @override
  Future<void> setCrossfade(CrossfadeSpec? spec) async {}
}
