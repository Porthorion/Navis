// Issue #479 (sweep item 479a): on the Darwin backends the first song of a
// replaced queue must play at its ReplayGain cut while phase 2 of the load is
// still filling the queue, not only once the load commits.
//
// Self-contained on purpose: the navis_audio_handler_navigation_*_test.dart suite has
// macOS-local failures, so this check lives in its own file with a trimmed
// copy of that file's fake player and handler setup.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart'
    show AudioServiceRepeatMode, AudioServiceShuffleMode;
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/data/listenbrainz_feedback_service.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/data/playback_transport_trace.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/streaming_quality.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';

import '../../../../helpers/test_database.dart';

/// Holds the resolve of [blockedSongId] (a song only phase 2 resolves) open
/// until [release] completes, so phase 1 has started the queue while phase 2
/// is still running.
class _GatedResolver extends Fake implements PlaybackSourceResolver {
  new(this.delegate, this.blockedSongId);
  final PlaybackSourceResolver delegate;
  String blockedSongId;
  var entered = Completer<void>();
  var release = Completer<void>();

  /// False lets [blockedSongId] resolve at once (an earlier load of the test).
  bool armed = true;

  /// The held resolve of [blockedSongId] fails once released.
  bool fail = false;

  /// Resolves to bare rolling-cache sources, as Android streams them.
  bool untagged = false;

  @override
  Uri? resolveArtUri(SongsTableData song) => delegate.resolveArtUri(song);
  @override
  PlaybackTransportTrace? get transportTrace => delegate.transportTrace;
  @override
  bool get supportsTranscodeOffset => delegate.supportsTranscodeOffset;
  @override
  Object get seekPreviewRepresentation => delegate.seekPreviewRepresentation;
  @override
  bool get supportsFastSeeking => delegate.supportsFastSeeking;

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (armed && song.id == blockedSongId) {
      if (!entered.isCompleted) entered.complete();
      await release.future;
      if (fail) throw StateError('resolve failed');
    }
    if (untagged) {
      final uri = Uri.parse(
        'https://example.invalid/rest/stream?id=${song.id}',
      );
      final file = File('unused-${song.id}');
      return ResolvedPlaybackSource.lockCachedStream(
        songId: song.id,
        lockCachingStreamUri: uri,
        // ignore: experimental_member_use, reason: Android rolling-cache playback uses it bare.
        lockCachingAudioSource: LockCachingAudioSource(uri, cacheFile: file),
        cachedFilePath: file.path,
        metadata: (await delegate.resolveForSong(song)).metadata,
      );
    }
    return await delegate.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
  }
}

/// Just the interruption stream, so ducking can be driven.
class _FakeAudioSession extends Fake implements AudioSession {
  final interruptions = StreamController<AudioInterruptionEvent>.broadcast();

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      interruptions.stream;
  @override
  Stream<void> get becomingNoisyEventStream => const Stream<void>.empty();
  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration =
        const AudioSessionConfiguration.music(),
  }) async => true;
}

class _NoopScrobbleService extends Fake implements ScrobbleService {
  @override
  Future<void> flushDue() async {}
  @override
  Future<void> dispose() async {}
  @override
  void start() {}
  @override
  Future<void> enqueueNowPlaying({
    required String songId,
    required String sessionKey,
    ScrobbleTrackPayload? track,
  }) async {}
  @override
  Future<void> enqueueSubmission({
    required String songId,
    required String sessionKey,
    ScrobbleTrackPayload? track,
  }) async {}
}

/// A trimmed copy of the navigation test's `_ControllableAudioPlayer`: just
/// enough native behaviour for a queue load, and every volume write recorded.
class _FakePlayer extends Fake implements AudioPlayer {
  @override
  ({bool running, int? port}) get debugProxyState =>
      (running: false, port: null);

  final _indices = StreamController<int?>.broadcast();
  final _events = StreamController<PlaybackEvent>.broadcast();
  final _discontinuities = StreamController<PositionDiscontinuity>.broadcast();
  final _shuffleModes = StreamController<bool>.broadcast();
  final _loopModes = StreamController<LoopMode>.broadcast();
  final _bufferedPositions = StreamController<Duration>.broadcast();
  List<AudioSource> _sources = <AudioSource>[];
  ProcessingState state = ProcessingState.idle;
  bool isPlaying = false;
  int? index;
  Duration _position = Duration.zero;
  LoopMode _loopMode = LoopMode.off;
  final List<double> appliedVolumes = [];

  /// While set, a seek to an entry reports the new index and then waits: the
  /// native player is already on the target but the seek call has not
  /// returned (an AVQueuePlayer / mpv jump in flight).
  Completer<void>? seekGate;

  /// While set, `setAudioSources` swaps the sequence in and reports it, then
  /// holds the apply open (just_audio broadcasts the new sequence before the
  /// platform load finishes).
  Completer<void>? applyGate;

  /// Completes once an apply reaches [applyGate].
  var applyEntered = Completer<void>();

  /// While true a seek returns with [currentIndex] still on the old entry and
  /// the index lands on a timer afterwards (mpv's index lag, #509).
  bool deferIndex = false;

  /// A seek to another entry waits here before the index moves; an error on it
  /// fails the seek.
  Completer<void>? indexGate;

  /// An entry removal waits here.
  Completer<void>? removeGate;

  /// Holds a removal after the native edit, before its caller goes on.
  Completer<void>? removedGate;
  Completer<void>? loopGate;
  Completer<void>? pauseGate;

  /// Each volume write with the native index it landed on.
  final List<(double, int?)> volumeWrites = [];

  @override
  PlaybackEvent get playbackEvent => PlaybackEvent(
    processingState: state,
    updatePosition: _position,
    duration: duration,
    currentIndex: index,
  );
  @override
  Stream<PlaybackEvent> get playbackEventStream => _events.stream;
  @override
  Stream<int?> get currentIndexStream => _indices.stream;
  @override
  Stream<PositionDiscontinuity> get positionDiscontinuityStream =>
      _discontinuities.stream;
  @override
  Stream<bool> get shuffleModeEnabledStream => _shuffleModes.stream;
  @override
  Stream<LoopMode> get loopModeStream => _loopModes.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufferedPositions.stream;
  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) => const Stream<Duration>.empty();
  @override
  Stream<IcyMetadata?> get icyMetadataStream =>
      const Stream<IcyMetadata?>.empty();
  @override
  IcyMetadata? get icyMetadata => null;

  @override
  Future<EqualizerStateMessage> getEqualizerState() async =>
      const EqualizerStateMessage(enabled: false);
  @override
  Future<EqualizerStateMessage> setEqualizer(
    EqualizerConfigurationMessage configuration,
  ) async => const EqualizerStateMessage(enabled: false);

  /// Every in-pipeline level push and boost-map send, oldest first; the two
  /// sends share one list so their order shows.
  final List<String> rgCalls = [];

  /// Fails the next levels push, as a native error would.
  bool failLevels = false;

  /// Every boost map sent, in order (a copy of the map).
  final boostMaps = <Map<IndexedAudioSource, double>>[];

  /// Every update push of in-pipeline levels, in order (a copy of the map).
  final levelPushes = <Map<IndexedAudioSource, double>>[];

  @override
  Future<void> setReplayGainLevels({
    required Map<IndexedAudioSource, double> bySource,
    bool live = false,
  }) async {
    rgCalls.add(live ? 'levels-live' : 'levels');
    levelPushes.add(Map.of(bySource));
    if (failLevels) {
      failLevels = false;
      throw PlatformException(code: 'error');
    }
  }

  @override
  Future<void> setReplayGainBoost({
    required double currentDb,
    Map<IndexedAudioSource, double> bySource = const {},
    Map<IndexedAudioSource, int> durationMsBySource = const {},
  }) async {
    rgCalls.add('boost');
    boostMaps.add(Map.of(bySource));
  }

  @override
  ProcessingState get processingState => state;
  @override
  bool get playing => isPlaying;
  @override
  int? get currentIndex => index;
  @override
  Duration get position => _position;
  @override
  Duration get bufferedPosition => Duration.zero;
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  double get volume => appliedVolumes.lastOrNull ?? 1;
  @override
  double get speed => 1;
  @override
  double get pitch => 1;
  @override
  LoopMode get loopMode => _loopMode;
  @override
  bool get shuffleModeEnabled => false;
  @override
  List<int> get effectiveIndices =>
      List<int>.generate(_sources.length, (value) => value);
  @override
  List<AudioSource> get audioSources =>
      List<AudioSource>.unmodifiable(_sources);
  @override
  List<IndexedAudioSource> get sequence => <IndexedAudioSource>[
    for (final source in _sources) ...source.sequence,
  ];

  @override
  Future<void> setVolume(double value) async {
    appliedVolumes.add(value);
    volumeWrites.add((value, index));
  }

  @override
  Future<void> setSpeed(double value) async {}
  @override
  Future<void> setPitch(double value) async {}
  @override
  Future<void> setLoopMode(LoopMode value) async {
    await loopGate?.future;
    _loopMode = value;
    _loopModes.add(value);
  }

  @override
  Future<void> setShuffleModeEnabled(bool value) async {}
  @override
  Future<void> shuffle() async {}

  @override
  Future<void> play() async {
    isPlaying = true;
    _events.add(playbackEvent);
  }

  @override
  Future<void> pause() async {
    await pauseGate?.future;
    isPlaying = false;
    _events.add(playbackEvent);
  }

  @override
  Future<void> stop() async {
    isPlaying = false;
    state = ProcessingState.idle;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (position != null) _position = position;
    final moveGate = indexGate;
    if (moveGate != null && index != null) await moveGate.future;
    if (index != null && deferIndex) {
      Timer(Duration.zero, () {
        this.index = index;
        _indices.add(index);
      });
      return;
    }
    if (index != null) this.index = index;
    _indices.add(this.index);
    final gate = seekGate;
    if (gate != null && index != null) await gate.future;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) => setAudioSources(
    [audioSource],
    preload: preload,
    initialIndex: initialIndex,
    initialPosition: initialPosition,
  );

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    _position = initialPosition ?? Duration.zero;
    _sources = List<AudioSource>.of(sources);
    index = sources.isEmpty ? null : initialIndex ?? 0;
    state = sources.isEmpty || !preload
        ? ProcessingState.idle
        : ProcessingState.ready;
    _indices.add(index);
    final gate = applyGate;
    if (gate != null) {
      if (!applyEntered.isCompleted) applyEntered.complete();
      await gate.future;
    }
    return const Duration(minutes: 3);
  }

  @override
  Future<void> addAudioSource(AudioSource source) async => _sources.add(source);
  @override
  Future<void> addAudioSources(List<AudioSource> sources) async =>
      _sources.addAll(sources);
  @override
  Future<void> insertAudioSource(int at, AudioSource source) =>
      insertAudioSources(at, [source]);
  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) async {
    _sources.insertAll(at, sources);
    if (index != null && at <= index!) index = index! + sources.length;
    _indices.add(index);
  }

  @override
  Future<void> moveAudioSource(int currentIndex, int newIndex) async {
    _sources.insert(newIndex, _sources.removeAt(currentIndex));
  }

  @override
  Future<void> removeAudioSourceAt(int index) async {
    await removeGate?.future;
    _sources.removeAt(index);
    if (this.index != null && index < this.index!) this.index = this.index! - 1;
    await removedGate?.future;
  }

  @override
  Future<void> removeAudioSourceRange(int start, int end) async {
    _sources.removeRange(start, end);
    final current = index;
    if (current != null && current >= end) index = current - (end - start);
  }

  @override
  Future<void> dispose() async {
    isPlaying = false;
    await _indices.close();
    await _events.close();
    await _discontinuities.close();
  }
}

typedef _Rig = ({
  NavisAudioHandler handler,
  _FakePlayer player,
  _GatedResolver resolver,
  _FakeAudioSession session,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  const count = 12;
  const firstSongGainDb = -12.0;

  // The preset the rig's runtime settings report; Custom at 0 dB is the
  // pre-preset behaviour, and a test changes it before applyRuntimeSettings.
  var loudness = ReplayGainLoudness.custom;
  String? modeOverride;
  setUp(() {
    loudness = ReplayGainLoudness.custom;
    modeOverride = null;
  });

  /// A handler on [caps] with the Dart cut through the player volume (no
  /// in-pipeline ReplayGain unless [pipeline]; [tap] instead installs the iOS
  /// equalizer tap and leaves the getter to decide), whose songs carry [trackGains]
  /// and [albumGains] (by index, default: the first song at
  /// [firstSongGainDb]) and [albums]. Phase 2 blocks on [blocked].
  Future<_Rig> create(
    PlaybackAdjustmentCapabilities caps, {
    required bool ios,
    String mode = 'track',
    double untaggedDb = replayGainFallbackUntaggedDb,
    Map<int, double> trackGains = const {0: firstSongGainDb},
    Map<int, double> albumGains = const {},
    Map<int, String> albums = const {},
    bool pipeline = false,
    bool tap = false,
    double? peak,
    String blocked = 'song-5',
    AudioPlayer Function()? crossfadeDeck,
    AudioPlayer Function()? rebuiltPlayer,
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
  }) async {
    final directory = await Directory.systemTemp.createTemp('navis-479a-');
    final database = createTestDatabase();
    await database.libraryDao.upsertAlbums([
      for (final id in albums.values.toSet())
        AlbumsTableCompanion.insert(id: id, name: id),
    ]);
    await database.libraryDao.upsertSongs([
      for (var i = 0; i < count; i++)
        SongsTableCompanion.insert(
          id: 'song-$i',
          title: 'Song $i',
          albumId: Value(albums[i]),
          replayGainTrackGain: Value(trackGains[i]),
          replayGainAlbumGain: Value(albumGains[i]),
          replayGainTrackPeak: Value(peak),
          replayGainAlbumPeak: Value(peak),
        ),
    ]);
    for (var i = 0; i < count; i++) {
      final file = File('${directory.path}/song-$i.mp3');
      await file.writeAsBytes(<int>[1, 2, 3]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-$i',
          filePath: file.path,
          fileSize: 3,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
    }
    final cache = RollingCacheManager(cacheDao: database.cacheDao);
    final resolver = _GatedResolver(
      PlaybackSourceResolver(
        cacheDao: database.cacheDao,
        libraryDao: database.libraryDao,
        rollingCacheManager: cache,
        readApiClient: () => null,
        readStreamingQuality: () => const StreamingQuality(label: 'original'),
        readRollingCacheDirectory: () async => directory,
        readCachedPlaybackFirst: () => true,
      ),
      blocked,
    );
    final player = _FakePlayer();
    final session = _FakeAudioSession();
    final handler = NavisAudioHandler(
      startPersonalRadio: (autoPlay, {isCurrent}) async => false,
      startPreferredMix: (_) async {},
      togglePreferredMix: (_) async {},
      libraryDao: database.libraryDao,
      playlistDao: database.playlistDao,
      playQueueDao: database.playQueueDao,
      matchFlowDao: database.matchFlowDao,
      historyDao: database.historyDao,
      sourceResolver: resolver,
      readApiClient: () => null,
      rollingCacheManager: cache,
      readRollingCacheBudgetBytes: () => 1024 * 1024,
      readScrobbleService: _NoopScrobbleService.new,
      readListenBrainzFeedbackService: () => ListenBrainzFeedbackService(
        dao: database.listenBrainzFeedbackDao,
        libraryDao: database.libraryDao,
        readCredentials: () async => null,
        createClient: () => throw StateError('not used'),
        readReachable: () => false,
      ),
      readRuntimeSettings: () => PlaybackRuntimeSettings(
        gaplessEnabled: true,
        fastSeekingEnabled: true,
        nextSongPrefetchAllowed: true,
        crossfadeEnabled: crossfadeDeck != null,
        crossfadeAllowStreaming: true,
        crossfadeDurationSeconds: 5,
        crossfadeType: 'normal',
        replayGainMode: modeOverride ?? mode,
        replayGainLoudness: loudness,
        replayGainPreamp: 0,
        replayGainUntaggedDb: untaggedDb,
        playbackSpeed: 1,
        albumQueueEnabled: false,
        matchFlowEnabled: false,
      ),
      adjustmentCapabilities: caps,
      replayGainInPipelineOverride: tap ? null : pipeline,
      equalizerCapabilities: tap ? EqCapabilities.available : null,
      starSyncDao: database.starSyncDao,
      player: player,
      crossfadePlayerFactory: crossfadeDeck,
      playerFactory: rebuiltPlayer,
      timeouts: timeouts,
      iosRuntimeOverride: ios,
      desktopRuntimeOverride: !ios,
      shuffleRandom: Random(7),
    );
    handler.debugWireAudioSession(session);
    addTearDown(() async {
      if (!resolver.release.isCompleted) resolver.release.complete();
      await handler.disposeHandler();
      await session.interruptions.close();
      await database.close();
      await directory.delete(recursive: true);
    });
    await handler.waitUntilReady();
    await handler.debugWaitForStartupQueueRestore();
    return (
      handler: handler,
      player: player,
      resolver: resolver,
      session: session,
    );
  }

  List<String> ids([int n = count]) => [for (var i = 0; i < n; i++) 'song-$i'];

  /// Starts a replacement and returns once phase 1 has played the start song
  /// and phase 2 is held at the gated song.
  Future<({Future<void> done})> startLoad(
    _Rig rig, {
    int startIndex = 0,
    List<String>? songs,
  }) async {
    final replaced = rig.handler.replaceQueue(
      songs ?? ids(),
      startIndex: startIndex,
      expandMatchFlows: false,
    );
    await rig.resolver.entered.future;
    await pumpEventQueue();
    expect(rig.handler.collectPlaybackDiagnostics()['queueSettled'], isFalse);
    return (done: replaced);
  }

  Future<void> settle(_Rig rig, ({Future<void> done}) load) async {
    rig.resolver.release.complete();
    await load.done;
    await pumpEventQueue();
    expect(rig.handler.collectPlaybackDiagnostics()['queueSettled'], isTrue);
  }

  for (final (name, caps, ios, curve) in [
    // AVQueuePlayer: linear volume.
    ('iOS', PlaybackAdjustmentCapabilities.ios, true, 20.0),
  ]) {
    double cutOf(double db) => pow(10, db / curve).toDouble();

    test('$name: the first song plays at its ReplayGain cut while phase 2 '
        'is still filling the queue', () async {
      final rig = await create(caps, ios: ios);
      final (:handler, :player, :resolver, session: _) = rig;
      final cut = cutOf(firstSongGainDb);

      final replaced = await startLoad(rig);

      expect(player.playing, isTrue, reason: 'phase 1 started the song');
      expect(player.currentIndex, 0);
      expect(handler.currentMediaItem?.id, 'song-0');
      expect(
        handler.collectPlaybackDiagnostics()['playerVolume'],
        closeTo(cut, 0.00001),
      );
      expect(
        player.volume,
        closeTo(cut, 0.00001),
        reason: 'song-0 is audible, so its $firstSongGainDb dB cut applies now',
      );

      await settle(rig, replaced);
      expect(player.volume, closeTo(cut, 0.00001));
    });

    test('$name: Smart reads the album run of the incoming queue during the '
        'load and does not step at the commit', () async {
      // Songs 0 and 1 share album A: album gain (-6 dB) applies to song 1,
      // though the load only holds song 1 (and, on iOS, song 2) so far.
      final rig = await create(
        caps,
        ios: ios,
        mode: 'smart',
        trackGains: const {1: -12},
        albumGains: const {1: -6},
        albums: const {0: 'A', 1: 'A'},
      );
      final replaced = await startLoad(rig, startIndex: 1);
      expect(rig.handler.currentMediaItem?.id, 'song-1');
      expect(rig.player.volume, closeTo(cutOf(-6), 0.00001));

      await settle(rig, replaced);
      expect(rig.player.volume, closeTo(cutOf(-6), 0.00001));
    });

    test('$name: nothing song-scoped is written before the new source is '
        'applied', () async {
      // song-1 plays at its own cut; the next replacement stops at its start
      // song's resolve, so song-1 is still the audible one.
      final rig = await create(
        caps,
        ios: ios,
        trackGains: const {0: -12, 1: -6},
        blocked: 'song-0',
      );
      await rig.handler.replaceQueue(['song-1', 'song-2']);
      final old = cutOf(-6);
      expect(rig.player.volume, closeTo(old, 0.00001));

      final replacing = rig.handler.replaceQueue(['song-0', 'song-3']);
      await rig.resolver.entered.future;
      await pumpEventQueue();
      final writes = rig.player.appliedVolumes.length;
      // A settings change is a volume write that goes through every load.
      await rig.handler.applyRuntimeSettings();
      await pumpEventQueue();
      expect(
        rig.player.appliedVolumes.length,
        writes,
        reason: 'song-0 is not in the player yet; song-1 is still audible',
      );
      expect(rig.player.volume, closeTo(old, 0.00001));

      await settle(rig, (done: replacing));
      expect(rig.player.volume, closeTo(cutOf(-12), 0.00001));
    });

    test('$name: ducking before the load keeps 0.4 x user x cut once the '
        'start song plays', () async {
      final rig = await create(caps, ios: ios);
      await rig.handler.setVolume(0.5);
      rig.session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await pumpEventQueue();

      final replaced = await startLoad(rig);
      final ducked = 0.4 * 0.5 * cutOf(firstSongGainDb);
      expect(rig.player.volume, closeTo(ducked, 0.00001));

      rig.session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(0.5 * cutOf(firstSongGainDb), 0.00001));

      await settle(rig, replaced);
      expect(rig.player.volume, closeTo(0.5 * cutOf(firstSongGainDb), 0.00001));
    });

    test('$name: the backend applies the cut in the pipeline, so the volume '
        'stays the base volume during and after the load', () async {
      final rig = await create(caps, ios: ios, pipeline: true);
      await rig.handler.setVolume(0.5);
      final replaced = await startLoad(rig);
      expect(rig.player.volume, closeTo(0.5, 0.00001));
      await settle(rig, replaced);
      expect(rig.player.volume, closeTo(0.5, 0.00001));
    });

    test('$name: radio never gets a cut', () async {
      final rig = await create(caps, ios: ios);
      await rig.handler.setVolume(0.5);
      await rig.handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(0.5, 0.00001));
    });
  }

  test("iOS: a song change during the load applies the new song's cut, "
      "not the start song's", () async {
    final rig = await create(
      PlaybackAdjustmentCapabilities.ios,
      ios: true,
      trackGains: const {0: -12, 1: -6},
    );
    final replaced = await startLoad(rig);
    expect(
      rig.player.audioSources.length,
      greaterThan(1),
      reason: 'iOS preloaded the next song in phase 1',
    );
    expect(rig.player.volume, closeTo(pow(10, -12 / 20), 0.00001));

    // The player moves on to the preloaded song while phase 2 is still busy.
    await rig.player.seek(Duration.zero, index: 1);
    await pumpEventQueue();
    expect(rig.handler.currentMediaItem?.id, 'song-1');
    expect(rig.player.volume, closeTo(pow(10, -6 / 20), 0.00001));

    await settle(rig, replaced);
    expect(rig.player.volume, closeTo(pow(10, -6 / 20), 0.00001));
  });
  // Issue #479 follow-up (I38): a manual skip that lands by seeking never goes
  // through the queue apply, so the player is already on the target while the
  // seek is pending. The target's cut applies then, not at the commit.
  for (final (name, caps, ios, curve) in [
    ('iOS', PlaybackAdjustmentCapabilities.ios, true, 20.0),
  ]) {
    double cutOf(double db) => pow(10, db / curve).toDouble();
    const gains = {0: -12.0, 1: -6.0, 2: -3.0, 3: -9.0, 4: -2.0};

    // Settled queue on song-2, then [action] with the seek held open.
    for (final (variant, action, targetIndex, targetGain) in [
      ('skip next', (NavisAudioHandler h) => h.skipToNext(), 3, -9.0),
      ('skip previous', (NavisAudioHandler h) => h.skipToPrevious(), 1, -6.0),
      (
        'skipToQueueItem',
        (NavisAudioHandler h) => h.skipToQueueItem(4),
        4,
        -2.0,
      ),
    ]) {
      test('$name: $variant applies the target cut while the seek is '
          'pending', () async {
        final rig = await create(caps, ios: ios, trackGains: gains);
        final (:handler, :player, resolver: _, session: _) = rig;
        await settle(rig, await startLoad(rig, startIndex: 2));
        expect(player.volume, closeTo(cutOf(-3), 0.00001));

        player.seekGate = Completer<void>();
        final skip = action(handler);
        await pumpEventQueue();
        expect(player.currentIndex, targetIndex, reason: 'seek is in flight');
        expect(handler.collectPlaybackDiagnostics()['queueSettled'], isFalse);
        expect(
          player.volume,
          closeTo(cutOf(targetGain), 0.00001),
          reason: 'the player is on the target, so its cut applies now',
        );

        player.seekGate!.complete();
        await skip;
        await pumpEventQueue();
        expect(player.volume, closeTo(cutOf(targetGain), 0.00001));
      });
    }

    test(
      '$name: a replacement that starts on the song now playing writes '
      'nothing until its source is applied (Smart picks another cut)',
      () async {
        // Song 1 in [1, 2] has no album neighbour (track gain -12); in
        // [0, 1, 2] it follows song 0 of its album (album gain -6).
        final rig = await create(
          caps,
          ios: ios,
          mode: 'smart',
          trackGains: const {1: -12},
          albumGains: const {1: -6},
          albums: const {0: 'A', 1: 'A', 2: 'B'},
          blocked: 'song-1',
        );
        rig.resolver.armed = false;
        await rig.handler.replaceQueue(['song-1', 'song-2']);
        rig.resolver.armed = true;
        expect(rig.handler.currentMediaItem?.id, 'song-1');
        expect(rig.player.volume, closeTo(cutOf(-12), 0.00001));

        final replacing = rig.handler.replaceQueue([
          'song-0',
          'song-1',
          'song-2',
        ], startIndex: 1);
        await rig.resolver.entered.future;
        await pumpEventQueue();
        final writes = rig.player.appliedVolumes.length;
        await rig.handler.applyRuntimeSettings();
        await pumpEventQueue();
        expect(
          rig.player.appliedVolumes.length,
          writes,
          reason:
              'the old entry of song-1 still plays; the new source is not in',
        );
        expect(rig.player.volume, closeTo(cutOf(-12), 0.00001));

        await settle(rig, (done: replacing));
        expect(rig.player.volume, closeTo(cutOf(-6), 0.00001));
      },
    );

    test('$name: a jump to another copy of the playing song takes the '
        "copy's Smart cut once the player is on it", () async {
      // [0, 1, 2, 1]: the copy at index 3 follows song 2 (album B), so it
      // plays at its track gain; the copy at index 1 follows song 0 (album).
      final rig = await create(
        caps,
        ios: ios,
        mode: 'smart',
        trackGains: const {1: -12},
        albumGains: const {1: -6},
        albums: const {0: 'A', 1: 'A', 2: 'B'},
      );
      await settle(
        rig,
        await startLoad(
          rig,
          startIndex: 1,
          songs: ['song-0', 'song-1', 'song-2', 'song-1', 'song-5'],
        ),
      );
      expect(rig.player.volume, closeTo(cutOf(-6), 0.00001));

      rig.player.seekGate = Completer<void>();
      final skip = rig.handler.skipToQueueItem(3);
      await pumpEventQueue();
      expect(rig.player.currentIndex, 3);
      expect(rig.player.volume, closeTo(cutOf(-12), 0.00001));
      rig.player.seekGate!.complete();
      await skip;
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(cutOf(-12), 0.00001));
    });

    test('$name: restarting the playing entry writes no other cut while '
        'the seek is pending', () async {
      final rig = await create(caps, ios: ios, trackGains: gains);
      await settle(rig, await startLoad(rig, startIndex: 2));
      rig.player.seekGate = Completer<void>();
      final skip = rig.handler.skipToQueueItem(2);
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(cutOf(-3), 0.00001));
      rig.player.seekGate!.complete();
      await skip;
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(cutOf(-3), 0.00001));
    });

    test(
      '$name: a settings change while the apply is in flight writes '
      'nothing, though the new entries are already in the sequence',
      () async {
        final rig = await create(caps, ios: ios, trackGains: gains);
        final (:handler, :player, :resolver, session: _) = rig;
        await settle(rig, await startLoad(rig, startIndex: 2));
        expect(player.volume, closeTo(cutOf(-3), 0.00001));

        player.applyGate = Completer<void>();
        final replacing = handler.replaceQueue(ids(), startIndex: 0);
        // The load does real file I/O, so a fixed number of event-loop turns
        // can end before the new sequence is in on a slow runner (#533).
        for (var i = 0; i < 400 && player.currentIndex != 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(player.currentIndex, 0, reason: 'the new sequence is in');
        expect(handler.collectPlaybackDiagnostics()['queueSettled'], isFalse);
        final writes = player.appliedVolumes.length;
        await handler.applyRuntimeSettings();
        await pumpEventQueue();
        expect(
          player.appliedVolumes.length,
          writes,
          reason: 'the apply has not returned, so song-2 may still be audible',
        );
        expect(player.volume, closeTo(cutOf(-3), 0.00001));

        player.applyGate!.complete();
        if (!resolver.release.isCompleted) resolver.release.complete();
        await replacing;
        await pumpEventQueue();
        expect(player.volume, closeTo(cutOf(-12), 0.00001));
      },
    );

    test('$name: a seek that returns before the index lands writes nothing '
        'onto the old entry', () async {
      final rig = await create(caps, ios: ios, trackGains: gains);
      final (:handler, :player, resolver: _, session: _) = rig;
      await settle(rig, await startLoad(rig, startIndex: 2));
      final before = player.volumeWrites.length;

      player.deferIndex = true;
      await handler.skipToNext();
      await pumpEventQueue();
      expect(player.currentIndex, 3);
      for (final (value, nativeIndex) in player.volumeWrites.skip(before)) {
        if ((value - cutOf(-9)).abs() < 0.00001) {
          expect(nativeIndex, 3, reason: 'the target cut only lands on it');
        }
      }
      expect(player.volume, closeTo(cutOf(-9), 0.00001));
    });

    test('$name: the backend applies the cut in the pipeline, so a pending '
        'skip leaves the volume at the base volume', () async {
      final rig = await create(
        caps,
        ios: ios,
        pipeline: true,
        trackGains: gains,
      );
      await rig.handler.setVolume(0.5);
      await settle(rig, await startLoad(rig, startIndex: 2));
      rig.player.seekGate = Completer<void>();
      final skip = rig.handler.skipToNext();
      await pumpEventQueue();
      expect(rig.player.currentIndex, 3);
      expect(rig.player.volume, closeTo(0.5, 0.00001));
      rig.player.seekGate!.complete();
      await skip;
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(0.5, 0.00001));
    });
  }

  // I26 phase A: on iOS with the equalizer tap the cut moves into each item's
  // audio mix, so the stamp, the pushes and a flat player volume all follow.
  group('iOS tap: the cut rides the item audio mix (I26)', () {
    const ios = PlaybackAdjustmentCapabilities.ios;
    const gains = {0: -12.0, 1: -6.0, 2: -3.0, 3: -9.0, 4: -2.0};

    double? stampOf(_FakePlayer player, int index) =>
        (player.audioSources[index] as IndexedAudioSource).replayGainDb;

    test('the start song and its iOS successor are stamped, the successor '
        'with the incoming play order (Smart album run)', () async {
      // Songs 1 and 2 share album A. The successor (song 2) is prepared before
      // the queue holds the new list, so it only gets the album gain (-6)
      // when it is stamped with the incoming play order.
      final rig = await create(
        ios,
        ios: true,
        tap: true,
        mode: 'smart',
        trackGains: const {1: -9, 2: -12},
        albumGains: const {1: -5, 2: -6},
        albums: const {1: 'A', 2: 'A'},
      );
      await startLoad(rig, startIndex: 1);
      expect(rig.player.audioSources.length, 2, reason: 'phase 1 sent two');
      expect(stampOf(rig.player, 0), -5);
      expect(stampOf(rig.player, 1), -6);
    });

    test('the volume stays the base volume during and after the load, and '
        'both the levels and the boost map are sent', () async {
      final rig = await create(ios, ios: true, tap: true);
      await rig.handler.setVolume(0.5);
      expect(rig.handler.replayGainInPipeline, isTrue);
      final replaced = await startLoad(rig);
      expect(rig.player.volume, closeTo(0.5, 0.00001));
      await settle(rig, replaced);
      expect(rig.player.volume, closeTo(0.5, 0.00001));
      expect(rig.player.rgCalls, contains('levels'));
      expect(rig.player.rgCalls, contains('boost'));
    });

    test('a pending skip (I38) leaves the volume at the base volume', () async {
      final rig = await create(ios, ios: true, tap: true, trackGains: gains);
      await rig.handler.setVolume(0.5);
      await settle(rig, await startLoad(rig, startIndex: 2));
      rig.player.seekGate = Completer<void>();
      final skip = rig.handler.skipToNext();
      await pumpEventQueue();
      expect(rig.player.currentIndex, 3);
      expect(rig.player.volume, closeTo(0.5, 0.00001));
      rig.player.seekGate!.complete();
      await skip;
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(0.5, 0.00001));
    });

    test('a failing levels push still sends the boost map', () async {
      final rig = await create(ios, ios: true, tap: true, trackGains: gains);
      await settle(rig, await startLoad(rig, startIndex: 2));
      rig.player.rgCalls.clear();
      rig.player.failLevels = true;
      await rig.handler.applyRuntimeSettings();
      await pumpEventQueue();
      expect(rig.player.rgCalls, ['levels-live', 'boost']);
    });

    test(
      'the boost map gives each copy of a song its own boost (#479c)',
      () async {
        // Song 1 is boosted +4 (track) or +2 (album, with song 0 next to it).
        final rig = await create(
          ios,
          ios: true,
          tap: true,
          mode: 'smart',
          trackGains: const {1: 4},
          albumGains: const {1: 2},
          albums: const {0: 'A', 1: 'A', 3: 'B'},
          peak: 0.1,
          blocked: 'song-3',
        );
        await settle(
          rig,
          await startLoad(
            rig,
            songs: ['song-0', 'song-1', 'song-3', 'song-1', 'song-3'],
          ),
        );
        await rig.handler.skipToQueueItem(3);
        await pumpEventQueue();
        final seq = rig.player.sequence;
        final map = rig.player.boostMaps.last;
        expect(map[seq[1]], 2, reason: 'next to song-0 (album A): album gain');
        expect(map[seq[3]], 4, reason: 'between B songs: track gain');
      },
    );

    test('Loud boosts past the peak ceiling while the tap limits; a live '
        'switch to Normal lowers the levels and the boost map', () async {
      // Full-scale songs (ceiling 0): song 1 at -2 dB is +5 at Loud, and at
      // Normal (+2) the ceiling leaves no room.
      loudness = ReplayGainLoudness.loud;
      final rig = await create(
        ios,
        ios: true,
        tap: true,
        trackGains: const {1: -2},
        peak: 1,
      );
      expect(rig.handler.replayGainLimiterSupported, isTrue);
      await settle(rig, await startLoad(rig, startIndex: 1));
      final song = rig.player.sequence[1];
      expect(rig.player.boostMaps.last[song], 5);
      expect(rig.player.levelPushes.last[song], 5);
      loudness = ReplayGainLoudness.normal;
      rig.player.rgCalls.clear();
      await rig.handler.applyRuntimeSettings();
      await pumpEventQueue();
      expect(rig.player.rgCalls, ['levels-live', 'boost']);
      expect(rig.player.boostMaps.last[song], 0);
      expect(rig.player.levelPushes.last[song], 0);
      expect(
        (rig.handler.collectPlaybackDiagnostics()['replayGain']! as Map)['db'],
        0,
      );
    });

    test('a song queued before a switch to Loud is lifted by the live push, '
        'and an untagged one is never boosted', () async {
      final rig = await create(
        ios,
        ios: true,
        tap: true,
        trackGains: const {1: -2},
        peak: 1,
      );
      await settle(rig, await startLoad(rig));
      final seq = rig.player.sequence;
      expect(rig.player.boostMaps.last[seq[1]], 0);
      loudness = ReplayGainLoudness.loud;
      await rig.handler.applyRuntimeSettings();
      await pumpEventQueue();
      expect(rig.player.boostMaps.last[seq[1]], 5);
      expect(rig.player.boostMaps.last[seq[2]], 0, reason: 'untagged');
      // Untagged follows the preset downwards: -8 + 7 = -1.
      expect(rig.player.levelPushes.last[seq[2]], -1);
    });

    test('mode off sends no boost at Loud', () async {
      loudness = ReplayGainLoudness.loud;
      final rig = await create(
        ios,
        ios: true,
        tap: true,
        mode: 'off',
        trackGains: const {1: -2},
        peak: 1,
      );
      await settle(rig, await startLoad(rig, startIndex: 1));
      expect(rig.player.boostMaps.last[rig.player.sequence[1]], 0);
    });

    test('the limiter is confirmed only with the tap installed', () async {
      final noTap = await create(ios, ios: true);
      expect(noTap.handler.replayGainLimiterSupported, isFalse);
    });

    test('without the tap the iOS rows keep the Dart volume cut', () async {
      final rig = await create(ios, ios: true, trackGains: gains);
      expect(rig.handler.replayGainInPipeline, isFalse);
      await settle(rig, await startLoad(rig, startIndex: 2));
      expect(rig.player.volume, closeTo(pow(10, -3 / 20), 0.00001));
      expect(rig.player.rgCalls, isNot(contains('levels')));
    });
  });

  test(
    'mpv without a confirmed limiter caps Loud at the peak ceiling',
    () async {
      // Unregistered media_kit: the probe never answered, so unknown is absent.
      loudness = ReplayGainLoudness.loud;
      final rig = await create(
        PlaybackAdjustmentCapabilities.mediaKit,
        ios: false,
        pipeline: true,
        trackGains: const {1: 3},
        peak: 0.5,
      );
      expect(rig.handler.replayGainLimiterSupported, isFalse);
      await settle(rig, await startLoad(rig, startIndex: 1));
      // Raw +10 dB, ceiling 6.02 dB: 1 dB under the ceiling, not the full 10.
      expect(
        rig.player.levelPushes.last[rig.player.sequence[1]],
        closeTo(-20 * log(0.5) / ln10 - 1, 0.001),
      );
    },
  );

  // Issue #479 (c): in the pipeline Smart decides per queue entry. A song
  // queued twice has two entries with their own neighbours, so each copy must
  // get its own level, its own stamp and its own display.
  for (final (name, caps, ios) in [
    ('mpv', PlaybackAdjustmentCapabilities.mediaKit, false),
    ('android', PlaybackAdjustmentCapabilities.android, false),
    ('ios', PlaybackAdjustmentCapabilities.ios, true),
  ]) {
    const albums = {0: 'A', 1: 'A', 2: 'A', 3: 'B', 5: 'C'};

    Future<_Rig> smart(
      List<String> songs, {
      int start = 0,
      String blocked = 'song-5',
    }) async {
      final rig = await create(
        caps,
        ios: ios,
        pipeline: true,
        mode: 'smart',
        trackGains: const {1: -12},
        albumGains: const {1: -6},
        albums: albums,
        blocked: blocked,
      );
      await settle(rig, await startLoad(rig, startIndex: start, songs: songs));
      return rig;
    }

    /// Smart's level of the entry at [i] of [songs]: song-1's album gain
    /// when a neighbour shares its album (A), else its track gain. [wrap]
    /// makes the queue circular (repeat all).
    double expectedAt(List<String> songs, int i, {bool wrap = false}) {
      String? albumAt(int k) {
        final at = wrap ? (k + songs.length) % songs.length : k;
        if (at < 0 || at >= songs.length) return null;
        return albums[int.parse(songs[at].substring(5))];
      }

      return albumAt(i - 1) == 'A' || albumAt(i + 1) == 'A' ? -6.0 : -12.0;
    }

    /// Jumps to [i] and checks the display, the stamp and the last push of
    /// that entry all carry [expected].
    Future<void> expectEntry(_Rig rig, int i, double expected) async {
      await rig.handler.skipToQueueItem(i);
      await pumpEventQueue();
      final seq = rig.player.sequence;
      final diagnostics = rig.handler.collectPlaybackDiagnostics();
      final shown = (diagnostics['replayGain']! as Map)['db'];
      expect(shown, expected, reason: '$name display at $i');
      expect(rig.player.levelPushes, isNotEmpty);
      expect(
        rig.player.levelPushes.last[seq[i]],
        expected,
        reason: '$name last push for the heard entry $i',
      );
    }

    test(
      '$name: pipeline Smart gives each copy of a song its own level',
      () async {
        final songs = [
          'song-0',
          'song-1',
          'song-2',
          'song-3',
          'song-1',
          'song-5',
        ];
        final rig = await smart(songs);
        await expectEntry(rig, 1, -6);
        expect(rig.player.sequence[1].replayGainDb, -6);
        expect(rig.player.sequence[4].replayGainDb, -12);
        await expectEntry(rig, 4, -12);
        expect(rig.player.levelPushes.last[rig.player.sequence[1]], -6);
        await expectEntry(rig, 1, -6);
      },
    );

    test(
      '$name: the copies swapped (the last copy has the album neighbours)',
      () async {
        final songs = [
          'song-3',
          'song-1',
          'song-5',
          'song-0',
          'song-1',
          'song-2',
        ];
        final rig = await smart(songs);
        await expectEntry(rig, 1, -12);
        await expectEntry(rig, 4, -6);
        await expectEntry(rig, 1, -12);
      },
    );

    test('$name: the copies swapped, starting on the last one', () async {
      final songs = [
        'song-3',
        'song-1',
        'song-5',
        'song-0',
        'song-1',
        'song-2',
      ];
      final rig = await smart(songs, start: 4);
      await expectEntry(rig, 1, -12);
      await expectEntry(rig, 4, -6);
    });

    test('$name: queue edits keep each copy on its own neighbours', () async {
      var songs = ['song-0', 'song-1', 'song-2', 'song-3', 'song-1', 'song-5'];
      final rig = await smart(songs);
      await rig.handler.removeQueueItemAt(2);
      songs = [...songs]..removeAt(2);
      await pumpEventQueue();
      // [0, 1, 3, 1, 5]: the first copy has song-0 (A) before it.
      await rig.handler.playNext(['song-1'], expandMatchFlows: false);
      songs = [...songs]..insert(1, 'song-1');
      await pumpEventQueue();
      expect(
        [for (final item in rig.handler.queue.value) item.id],
        songs,
        reason: 'the queue after the edits',
      );
      for (var i = 0; i < songs.length; i++) {
        if (songs[i] != 'song-1') continue;
        await expectEntry(rig, i, expectedAt(songs, i));
      }
    });

    test('$name: repeat all moves the wrap neighbours per copy', () async {
      final songs = ['song-1', 'song-3', 'song-5', 'song-1'];
      final rig = await smart(songs);
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      await pumpEventQueue();
      for (final i in [3, 0, 3]) {
        await expectEntry(rig, i, expectedAt(songs, i, wrap: true));
      }
    });

    test(
      '$name: shuffle gives each copy its neighbours in the new order',
      () async {
        final rig = await smart([
          'song-0',
          'song-1',
          'song-2',
          'song-3',
          'song-1',
          'song-5',
        ]);
        await rig.handler.setShuffleMode(AudioServiceShuffleMode.all);
        await pumpEventQueue();
        final songs = [for (final item in rig.handler.queue.value) item.id];
        for (var i = 0; i < songs.length; i++) {
          if (songs[i] != 'song-1') continue;
          await expectEntry(rig, i, expectedAt(songs, i));
        }
      },
    );

    test('$name: adjacent copies of a song both take the album gain', () async {
      final songs = ['song-0', 'song-1', 'song-1', 'song-3'];
      final rig = await smart(songs, blocked: 'song-3');
      await expectEntry(rig, 1, -6);
      await expectEntry(rig, 2, -6);
      await expectEntry(rig, 1, -6);
    });
  }

  group('volume writes while a newer pick loads (#1471)', () {
    // song-0 is the old song (-10 dB); 1 (-3 dB) and 2 (0 dB) are picks.
    const gains = {0: -10.0, 1: -3.0, 2: 0.0, 3: -6.0, 4: -10.0};
    double level(double db, [double user = 0.5]) => user * pow(10, db / 20);

    /// [first] settled and playing at user volume 0.5.
    Future<_Rig> playing({
      String first = 'song-0',
      String mode = 'track',
      Map<int, double> trackGains = gains,
      Map<int, double> albumGains = const {},
      Map<int, String> albums = const {},
      AudioPlayer Function()? crossfadeDeck,
      AudioPlayer Function()? rebuiltPlayer,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    }) async {
      final rig = await create(
        PlaybackAdjustmentCapabilities.ios,
        ios: true,
        mode: mode,
        trackGains: trackGains,
        albumGains: albumGains,
        albums: albums,
        crossfadeDeck: crossfadeDeck,
        rebuiltPlayer: rebuiltPlayer,
        timeouts: timeouts,
      );
      rig.resolver.armed = false;
      await rig.handler.setVolume(0.5);
      await rig.handler.replaceQueue([first, 'song-4']);
      await pumpEventQueue();
      return rig;
    }

    /// Picks [song] and holds it at its resolve.
    Future<({Future<void> done})> pick(_Rig rig, String song) async {
      rig.resolver
        ..blockedSongId = song
        ..armed = true
        ..fail = false
        ..entered = Completer<void>()
        ..release = Completer<void>();
      final done = rig.handler.replaceQueue([song, 'song-4']);
      unawaited(done.catchError((Object _) {}));
      await rig.resolver.entered.future;
      await pumpEventQueue();
      return (done: done);
    }

    Future<void> land(_Rig rig, Future<void> done) async {
      rig.resolver.release.complete();
      await done;
      await pumpEventQueue();
    }

    /// Picks [song] and holds its apply: its entries are in the sequence.
    Future<({Future<void> done})> pickApplying(_Rig rig, String song) async {
      rig.player
        ..applyGate = Completer<void>()
        ..applyEntered = Completer<void>();
      final done = rig.handler.replaceQueue([song, 'song-4']);
      unawaited(done.catchError((Object _) {}));
      await rig.player.applyEntered.future;
      await pumpEventQueue();
      expect(
        navisNativeSourceSongId(rig.player.sequence[rig.player.index!]),
        song,
      );
      return (done: done);
    }

    Future<void> openApply(_Rig rig) async {
      final gate = rig.player.applyGate!;
      rig.player.applyGate = null;
      gate.complete();
      await pumpEventQueue();
    }

    /// Every write [action] causes is [expected], and there is one.
    Future<void> writes(
      _Rig rig,
      double expected,
      Future<void> Function() action, {
      String? reason,
    }) async {
      final before = rig.player.appliedVolumes.length;
      await action();
      await pumpEventQueue();
      final after = rig.player.appliedVolumes.skip(before).toList();
      expect(after, isNotEmpty, reason: reason);
      expect(after, everyElement(closeTo(expected, 0.00001)), reason: reason);
    }

    test('a: the slider during a resolving pick', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-1');
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      await land(rig, done);
      expect(rig.player.volume, closeTo(level(-3, 0.6), 0.00001));
    });

    test('b: a duck begins and ends during a resolving pick', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-1');
      for (final (begin, expected) in [
        (true, level(-10, 0.2)),
        (false, level(-10)),
      ]) {
        await writes(rig, expected, () async {
          rig.session.interruptions.add(
            AudioInterruptionEvent(begin, AudioInterruptionType.duck),
          );
        });
      }
      await land(rig, done);
    });

    test('c: a ReplayGain mode change during a resolving pick', () async {
      final rig = await playing(albumGains: const {0: -6, 1: -1});
      final (:done) = await pick(rig, 'song-1');
      modeOverride = 'album';
      await rig.handler.applyRuntimeSettings();
      // The old song keeps the factor last written for it until a load lands.
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      await land(rig, done);
      expect(rig.player.volume, closeTo(level(-1, 0.6), 0.00001));
    });

    test('d: a cross-fade cancelled by a pick', () async {
      final deck = _FakePlayer();
      final rig = await playing(crossfadeDeck: () => deck);
      await rig.handler.debugStartCrossfade();
      await pumpEventQueue();
      expect(deck.playing, isTrue, reason: 'the fade started');
      late Future<void> done;
      await writes(rig, level(-10), () async {
        done = (await pick(rig, 'song-1')).done;
      });
      await land(rig, done);
      expect(rig.player.volume, closeTo(level(-3), 0.00001));
    });

    test('d: a cross-fade cancelled by a skip to a queue item', () async {
      final deck = _FakePlayer();
      final rig = await playing(crossfadeDeck: () => deck);
      await rig.handler.debugStartCrossfade();
      await pumpEventQueue();
      expect(deck.playing, isTrue, reason: 'the fade started');
      rig.player.seekGate = Completer<void>();
      final before = rig.player.volumeWrites.length;
      final skip = rig.handler.skipToQueueItem(1);
      await pumpEventQueue();
      for (final (value, index) in rig.player.volumeWrites.skip(before)) {
        if (index == 0) {
          expect(value, closeTo(level(-10), 0.00001), reason: 'old entry');
        }
      }
      rig.player.seekGate!.complete();
      await skip;
    });

    test('e: a warm mute released by a failed pick', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-1');
      await writes(rig, 0, () async {
        rig.handler.debugArmWarmMute(null);
      });
      rig.resolver.fail = true;
      await writes(rig, level(-10), () async {
        rig.resolver.release.complete();
        await expectLater(done, throwsA(anything));
      });
      expect(rig.handler.debugWarmMuteArmed, isFalse);
    });

    test('e: a warm mute released after a superseded pick', () async {
      final rig = await playing();
      final (done: first) = await pick(rig, 'song-1');
      rig.handler.debugArmWarmMute(null);
      await pumpEventQueue();
      final firstRelease = rig.resolver.release;
      rig.resolver
        ..blockedSongId = 'song-2'
        ..release = Completer<void>();
      final second = rig.handler.replaceQueue(['song-2', 'song-4']);
      unawaited(second.catchError((Object _) {}));
      final before = rig.player.appliedVolumes.length;
      firstRelease.complete();
      await pumpEventQueue();
      expect(rig.player.appliedVolumes.skip(before), everyElement(0));
      rig.resolver.fail = true;
      await writes(rig, level(-10), () async {
        rig.resolver.release.complete();
        await expectLater(second, throwsA(anything));
      });
      await first.catchError((Object _) {});
    });

    test('e: a warm mute released by a stop during a pick', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-1');
      rig.handler.debugArmWarmMute(null);
      await pumpEventQueue();
      await writes(rig, level(-10), () async {
        final stopped = rig.handler.stop();
        rig.resolver.release.complete();
        await stopped;
        await done.catchError((Object _) {});
      });
    });

    for (final (name, oldSong, newDb, held) in [
      ('a quieter', 'song-0', -3.0, -10.0),
      ('a louder', 'song-3', 0.0, -6.0),
    ]) {
      test(
        'f: a superseded finished load ($name pick), then the slider',
        () async {
          final rig = await playing(first: oldSong);
          final newSong = newDb == 0 ? 'song-2' : 'song-1';
          rig.resolver.armed = false;
          final (done: first) = await pickApplying(rig, newSong);
          rig.resolver
            ..blockedSongId = 'song-0'
            ..armed = true;
          final second = rig.handler.replaceQueue(['song-0', 'song-4']);
          unawaited(second.catchError((Object _) {}));
          await writes(
            rig,
            level(held),
            () => openApply(rig),
            reason: 'never louder than the song that last landed, or itself',
          );
          await writes(rig, level(held, 0.6), () => rig.handler.setVolume(0.6));
          await land(rig, second);
          await first.catchError((Object _) {});
          expect(rig.player.volume, closeTo(level(-10, 0.6), 0.00001));
        },
      );
    }

    for (final (name, oldSong, newSong, lowest) in [
      ('quieter old song', 'song-0', 'song-1', -10.0),
      ('quieter new song', 'song-2', 'song-0', -10.0),
    ]) {
      test('g: the slider during a held apply, $name', () async {
        final rig = await playing(first: oldSong);
        final (:done) = await pickApplying(rig, newSong);
        await writes(rig, level(lowest, 0.6), () => rig.handler.setVolume(0.6));
        await openApply(rig);
        await done;
      });
    }

    test(
      'g: Smart keeps the old song on its album gain during a held apply',
      () async {
        final rig = await playing(
          mode: 'smart',
          trackGains: const {0: -3, 1: -3, 4: -3},
          albumGains: const {0: -10, 4: -10},
          albums: const {0: 'A', 1: 'B', 4: 'A'},
        );
        expect(rig.player.volume, closeTo(level(-10), 0.00001));
        final (:done) = await pickApplying(rig, 'song-1');
        await writes(rig, level(-10, 0.4), () => rig.handler.setVolume(0.4));
        await openApply(rig);
        await done;
      },
    );

    test('h: a station starts over a song', () async {
      final rig = await playing();
      rig.player.applyGate = Completer<void>();
      final done = rig.handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      await writes(
        rig,
        level(-10, 0.6),
        () => rig.handler.setVolume(0.6),
        reason: 'before the station source is in',
      );
      await rig.player.applyEntered.future;
      await writes(
        rig,
        level(-10, 0.4),
        () => rig.handler.setVolume(0.4),
        reason: 'while the station apply is held',
      );
      await openApply(rig);
      await done;
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(0.4, 0.00001));
    });

    test('h: a song picked over a station', () async {
      final rig = await playing();
      await rig.handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      await pumpEventQueue();
      final (:done) = await pick(rig, 'song-1');
      await writes(rig, 0.6, () => rig.handler.setVolume(0.6));
      await land(rig, done);
      expect(rig.player.volume, closeTo(level(-3, 0.6), 0.00001));
    });

    for (final (song, db) in [('song-1', -3.0), ('song-2', 0.0)]) {
      test(
        'i: after landing the new song has exactly its level ($db dB)',
        () async {
          final rig = await playing();
          final (:done) = await pick(rig, song);
          await writes(rig, level(db), () => land(rig, done));
        },
      );
    }

    test('j: a failed pick leaves the old song at its own level', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-1');
      await rig.handler.setVolume(0.6);
      rig.resolver.fail = true;
      await writes(rig, level(-10, 0.6), () async {
        rig.resolver.release.complete();
        await expectLater(done, throwsA(anything));
      });
    });

    test('k: the same song replaced by itself keeps its level', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-0');
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      await land(rig, done);
      expect(rig.player.volume, closeTo(level(-10, 0.6), 0.00001));
    });

    test('l: ReplayGain off writes the plain user volume', () async {
      final rig = await playing(mode: 'off');
      final (:done) = await pick(rig, 'song-1');
      await writes(rig, 0.6, () => rig.handler.setVolume(0.6));
      await writes(rig, 0.6, () => land(rig, done));
    });

    test('m: a second pick while the first one is applying', () async {
      final rig = await playing();
      final (done: first) = await pickApplying(rig, 'song-1');
      final second = rig.handler.replaceQueue(['song-2', 'song-4']);
      unawaited(second.catchError((Object _) {}));
      await pumpEventQueue();
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      await openApply(rig);
      await second;
      await first.catchError((Object _) {});
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(level(0, 0.6), 0.00001));
    });

    /// [playing] on a 0 dB song, with a -10 dB and a -3 dB song queued.
    Future<_Rig> queued({
      AudioPlayer Function()? rebuiltPlayer,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    }) async {
      final rig = await playing(
        first: 'song-2',
        rebuiltPlayer: rebuiltPlayer,
        timeouts: timeouts,
      );
      await rig.handler.replaceQueue(['song-2', 'song-4', 'song-1']);
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(level(0), 0.00001));
      return rig;
    }

    test('n: a superseded in-queue pick whose seek still completes', () async {
      final rig = await queued();
      final first = rig.player.indexGate = Completer<void>();
      final a = rig.handler.skipToQueueItem(1);
      await pumpEventQueue();
      final second = rig.player.indexGate = Completer<void>();
      final b = rig.handler.skipToQueueItem(2);
      await pumpEventQueue();
      first.complete();
      await pumpEventQueue();
      expect(rig.player.index, 1, reason: 'the first pick is audible');
      expect(rig.player.volume, closeTo(level(-10), 0.00001));
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      second.complete();
      await a;
      await b;
      await pumpEventQueue();
      expect(rig.player.volume, closeTo(level(-3, 0.6), 0.00001));
    });

    test(
      'o: a station and the song after it land at their own level',
      () async {
        final rig = await playing();
        await writes(
          rig,
          0.5,
          () => rig.handler.playRadioStream(
            stationId: 'fixture',
            stationName: 'Fixture',
            streamUrl: 'https://radio.example.invalid/live',
          ),
        );
        await rig.handler.replaceQueue(['song-1', 'song-4']);
        await pumpEventQueue();
        expect(rig.player.volume, closeTo(level(-3), 0.00001));
      },
    );

    test('p: a failed pick raises the playing song back', () async {
      final rig = await queued();
      final gate = rig.player.indexGate = Completer<void>();
      final skip = rig.handler.skipToQueueItem(1);
      unawaited(skip.catchError((Object _) {}));
      await pumpEventQueue();
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      rig.player.indexGate = null;
      await writes(rig, level(0, 0.6), () async {
        gate.completeError(StateError('seek failed'));
        await skip.catchError((Object _) {});
      });
      expect(rig.player.index, 0);
    });

    test('q: a slider during a pick after a cross-fade hand-over', () async {
      final deck = _FakePlayer();
      final rig = await playing(first: 'song-2', crossfadeDeck: () => deck);
      await rig.handler.debugStartCrossfade();
      await pumpEventQueue();
      expect(deck.playing, isTrue, reason: 'the fade started');
      await rig.handler.debugCompleteCrossfade();
      await pumpEventQueue();
      expect(deck.volume, closeTo(level(-10), 0.00001));
      final (:done) = await pick(rig, 'song-1');
      final before = deck.appliedVolumes.length;
      await rig.handler.setVolume(0.6);
      await pumpEventQueue();
      final after = deck.appliedVolumes.skip(before);
      expect(after, isNotEmpty);
      expect(after, everyElement(closeTo(level(-10, 0.6), 0.00001)));
      await land(rig, done);
    });

    test('r: a duck begins during a load and ends after it landed', () async {
      final rig = await playing();
      final (:done) = await pick(rig, 'song-1');
      Future<void> duck(bool begin) async => rig.session.interruptions.add(
        AudioInterruptionEvent(begin, AudioInterruptionType.duck),
      );
      await writes(rig, level(-10, 0.2), () => duck(true));
      await writes(rig, level(-3, 0.2), () => land(rig, done));
      await writes(rig, level(-3), () => duck(false));
    });

    test(
      'p: a failed apply leaves the playing song at its own level',
      () async {
        final rig = await playing(first: 'song-2');
        final (:done) = await pickApplying(rig, 'song-0');
        final gate = rig.player.applyGate!;
        rig.player.applyGate = null;
        gate.completeError(StateError('apply failed'));
        await done.catchError((Object _) {});
        await pumpEventQueue();
        final songId = navisNativeSourceSongId(
          rig.player.sequence[rig.player.index!],
        )!;
        final db = gains[int.parse(songId.split('-').last)]!;
        expect(rig.player.volume, closeTo(level(db), 0.00001), reason: songId);
      },
    );

    test('s: a queue reload that lands while a pick waits', () async {
      final rebuilt = _FakePlayer()..applyGate = Completer<void>();
      final rig = await queued(
        rebuiltPlayer: () => rebuilt,
        timeouts: const NavisPlaybackTimeouts(
          reset: Duration(milliseconds: 200),
        ),
      );
      // An entry removal hangs and its timeout reloads the queue. The playing
      // song no longer resolves, so the reload lands on the -10 dB one.
      rig.player.removeGate = Completer<void>();
      rig.resolver
        ..blockedSongId = 'song-2'
        ..armed = true
        ..fail = true
        ..release = (Completer<void>()..complete());
      final removed = rig.handler
          .removeQueueItemAt(2)
          .catchError((Object _) {});
      await rebuilt.applyEntered.future;
      rig.resolver
        ..blockedSongId = 'song-3'
        ..release = Completer<void>();
      final done = rig.handler.replaceQueue(['song-3', 'song-4']);
      unawaited(done.catchError((Object _) {}));
      await pumpEventQueue();
      rebuilt.applyGate!.complete();
      rebuilt.applyGate = null;
      await removed;
      await pumpEventQueue();
      expect(rebuilt.volume, closeTo(level(-10), 0.00001));
      await rig.handler.setVolume(0.6);
      await pumpEventQueue();
      expect(rebuilt.volume, closeTo(level(-10, 0.6), 0.00001));
      rig.resolver
        ..fail = false
        ..release.complete();
      await done.catchError((Object _) {});
    });

    test('t: a superseded load writes nothing once disposal began', () async {
      final rig = await playing();
      final (done: first) = await pickApplying(rig, 'song-1');
      final second = rig.handler.replaceQueue(['song-2', 'song-4']);
      unawaited(second.catchError((Object _) {}));
      await pumpEventQueue();
      final disposed = rig.handler.disposeHandler();
      await pumpEventQueue();
      final before = rig.player.appliedVolumes.length;
      await openApply(rig);
      await disposed;
      await first.catchError((Object _) {});
      expect(rig.player.appliedVolumes.skip(before), isEmpty);
    });

    test('u: a hand-over that finishes while a Next waits', () async {
      final deck = _FakePlayer();
      final rig = await playing(first: 'song-2', crossfadeDeck: () => deck);
      await rig.handler.replaceQueue(['song-2', 'song-4', 'song-1', 'song-3']);
      await pumpEventQueue();
      // An edit holds the queue lane, which the two Nexts wait behind.
      final edit = rig.player.removeGate = Completer<void>();
      final removed = rig.handler.removeQueueItemAt(3);
      await pumpEventQueue();
      await rig.handler.debugStartCrossfade();
      await pumpEventQueue();
      final first = rig.handler.skipToNext();
      final second = rig.handler.skipToNext();
      await rig.handler.debugCompleteCrossfade();
      await pumpEventQueue();
      expect(deck.volume, closeTo(level(-10), 0.00001), reason: 'swapped');
      await rig.handler.setVolume(0.6);
      await pumpEventQueue();
      expect(deck.volume, closeTo(level(-10, 0.6), 0.00001));
      edit.complete();
      await removed;
      await first;
      await second;
    });

    test('v: the first write, with no song yet, is the user volume', () async {
      final rig = await playing();
      expect(rig.player.appliedVolumes.first, 1);
    });

    /// The old queue moves to entry [to] by itself.
    Future<void> advance(_Rig rig, int to) async {
      rig.player.index = to;
      rig.player._indices.add(to);
      await pumpEventQueue();
    }

    /// song-4 (-10 dB) is sounding: at most its level, and after a slider move.
    Future<void> atQuietLevel(_Rig rig) async {
      expect(rig.player.volume, lessThanOrEqualTo(level(-10) + 0.00001));
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
    }

    test('w: the old queue advances while a pick resolves', () async {
      final rig = await playing(first: 'song-2');
      final (:done) = await pick(rig, 'song-1');
      await advance(rig, 1);
      await atQuietLevel(rig);
      await land(rig, done);
      expect(rig.player.volume, closeTo(level(-3, 0.6), 0.00001));
    });

    test(
      'w: also when the next entry is a cache source without a tag',
      () async {
        final rig = await playing(first: 'song-2');
        // ignore: experimental_member_use, reason: Android rolling-cache playback uses it bare.
        rig.player._sources[1] = LockCachingAudioSource(
          Uri.parse('https://example.invalid/rest/stream?id=song-4'),
          cacheFile: File('unused'),
        );
        expect(rig.player.sequence[1].tag, isNull);
        final (:done) = await pick(rig, 'song-1');
        await advance(rig, 1);
        await atQuietLevel(rig);
        await land(rig, done);
      },
    );

    test('x: a pick made before the advance is reported', () async {
      final rig = await playing(first: 'song-2');
      rig.player.index = 1; // native is already on the next song
      rig.player._indices.add(1);
      final (:done) = await pick(rig, 'song-1');
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      await land(rig, done);
    });

    for (final advanceFirst in [true, false]) {
      test('y: the old queue advances and a station waits, '
          'advance first $advanceFirst', () async {
        final rig = await playing(first: 'song-2');
        await rig.handler.replaceQueue(['song-2', 'song-4', 'song-1']);
        final edit = rig.player.removeGate = Completer<void>();
        final removed = rig.handler.removeQueueItemAt(2);
        await pumpEventQueue();
        if (advanceFirst) await advance(rig, 1);
        final station = rig.handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        // The station supersedes the removal.
        unawaited(removed.catchError((Object _) {}));
        await pumpEventQueue();
        if (advanceFirst) {
          // Advanced before there was a load: the next write levels it.
          await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
        } else {
          await advance(rig, 1);
          await atQuietLevel(rig);
        }
        edit.complete();
        await station;
        await pumpEventQueue();
        expect(rig.player.volume, closeTo(0.6, 0.00001));
      });
    }

    test('zg: an advance just after a station pick keeps the song\'s level '
        'once the station owns the queue', () async {
      final rig = await playing(first: 'song-2');
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      // Holds the station between clearing the queue and applying its source.
      final held = rig.player.loopGate = Completer<void>();
      final station = rig.handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      await advance(rig, 1);
      expect(navisNativeSourceSongId(rig.player.sequence[1]), 'song-4');
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      rig.player.loopGate = null;
      held.complete();
      await station;
      expect(rig.player.volume, closeTo(0.6, 0.00001));
    });

    test('z: the old queue advances under a station apply', () async {
      final rig = await playing(first: 'song-2');
      rig.player
        ..applyGate = Completer<void>()
        ..applyEntered = Completer<void>();
      final station = rig.handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      await rig.player.applyEntered.future;
      await pumpEventQueue();
      await writes(rig, level(0, 0.6), () => rig.handler.setVolume(0.6));
      await openApply(rig);
      await station;
    });

    test('za: the playing song is removed just before Next', () async {
      final rig = await playing(first: 'song-2');
      await rig.handler.replaceQueue(['song-2', 'song-4', 'song-1']);
      final edit = rig.player.removedGate = Completer<void>();
      final removed = rig.handler.removeQueueItemAt(0);
      await pumpEventQueue();
      expect(
        navisNativeSourceSongId(rig.player.sequence[rig.player.index!]),
        'song-4',
      );
      final next = rig.handler.skipToNext();
      await pumpEventQueue();
      await writes(rig, level(-10, 0.6), () => rig.handler.setVolume(0.6));
      rig.player.removedGate = null;
      edit.complete();
      await removed;
      await next;
    });

    test(
      'zb: a jump waits after the outgoing deck advanced mid-fade',
      () async {
        final deck = _FakePlayer();
        final rig = await playing(first: 'song-2', crossfadeDeck: () => deck);
        await rig.handler.replaceQueue([
          'song-2',
          'song-4',
          'song-1',
          'song-3',
        ]);
        await pumpEventQueue();
        final edit = rig.player.removeGate = Completer<void>();
        final removed = rig.handler.removeQueueItemAt(3);
        await pumpEventQueue();
        await rig.handler.debugStartCrossfade();
        await pumpEventQueue();
        await advance(rig, 1);
        final skip = rig.handler.skipToQueueItem(2);
        await pumpEventQueue();
        // The fade hands over at once: the old deck is silent, and the incoming
        // one holds song-4.
        await rig.handler.setVolume(0.6);
        await pumpEventQueue();
        expect(rig.player.volume, 0);
        expect(deck.volume, lessThanOrEqualTo(level(-10, 0.6) + 0.00001));
        edit.complete();
        await removed;
        await skip;
      },
    );

    test('ze: an index event of a queue edit writes no level', () async {
      final rig = await playing(first: 'song-2');
      await rig.handler.replaceQueue(['song-2', 'song-4', 'song-1']);
      final edit = rig.player.removeGate = Completer<void>();
      final removed = rig.handler.removeQueueItemAt(2);
      await pumpEventQueue();
      final before = rig.player.appliedVolumes.length;
      await advance(rig, 1);
      expect(rig.player.appliedVolumes.skip(before), isEmpty);
      edit.complete();
      await removed;
    });

    test(
      'zd: a slider move during the hand-over, with a jump waiting',
      () async {
        final deck = _FakePlayer();
        final rig = await playing(first: 'song-2', crossfadeDeck: () => deck);
        await rig.handler.replaceQueue([
          'song-2',
          'song-4',
          'song-1',
          'song-3',
        ]);
        await pumpEventQueue();
        final edit = rig.player.removeGate = Completer<void>();
        final removed = rig.handler.removeQueueItemAt(3);
        await pumpEventQueue();
        await rig.handler.debugStartCrossfade();
        await pumpEventQueue();
        final skip = rig.handler.skipToQueueItem(2);
        await pumpEventQueue();
        // Holds the hand-over after the decks swap.
        final held = rig.player.pauseGate = Completer<void>();
        final handOver = rig.handler.debugCompleteCrossfade();
        await pumpEventQueue();
        final before = deck.appliedVolumes.length;
        await rig.handler.setVolume(0.6);
        expect(
          deck.appliedVolumes.skip(before),
          everyElement(lessThanOrEqualTo(level(-10, 0.6) + 0.00001)),
        );
        expect(deck.appliedVolumes.skip(before), isNotEmpty);
        rig.player.pauseGate = null;
        held.complete();
        await handOver;
        edit.complete();
        await removed;
        await skip;
      },
    );

    test(
      'the first song on an empty player is levelled without a tag',
      () async {
        final rig = await create(PlaybackAdjustmentCapabilities.ios, ios: true);
        rig.resolver
          ..armed = false
          ..untagged = true;
        final gate = rig.player.applyGate = Completer<void>();
        final done = rig.handler.replaceQueue([
          'song-0',
        ], expandMatchFlows: false);
        await rig.player.applyEntered.future;
        expect(rig.player.sequence.single.tag, isNull);
        expect(
          rig.player.volume,
          closeTo(pow(10, firstSongGainDb / 20), 0.00001),
        );
        gate.complete();
        await done;
      },
    );

    test('zf: a landed station keeps the user volume with an untagged '
        'gain set', () async {
      final rig = await create(
        PlaybackAdjustmentCapabilities.ios,
        ios: true,
        trackGains: gains,
        untaggedDb: -6,
      );
      rig.resolver.armed = false;
      await rig.handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      await writes(rig, 0.6, () => rig.handler.setVolume(0.6));
    });

    for (final (pickIndex, pickDb) in [(2, 0), (3, -3)]) {
      for (final slider in [true, false]) {
        test('zc: a fade keeps the outgoing level while a jump to the '
            '$pickDb dB song waits, slider $slider', () async {
          final deck = _FakePlayer();
          final rig = await playing(crossfadeDeck: () => deck);
          await rig.handler.replaceQueue([
            'song-0',
            'song-4',
            'song-2',
            'song-1',
            'song-3',
          ]);
          await pumpEventQueue();
          final edit = rig.player.removeGate = Completer<void>();
          final removed = rig.handler.removeQueueItemAt(4);
          await pumpEventQueue();
          await rig.handler.debugStartCrossfade();
          await pumpEventQueue();
          final skip = rig.handler.skipToQueueItem(pickIndex);
          await pumpEventQueue();
          final before = rig.player.appliedVolumes.length;
          if (slider) {
            await rig.handler.setVolume(0.6);
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 600));
          }
          await pumpEventQueue();
          final user = slider ? 0.6 : 0.5;
          final outgoing = rig.player.appliedVolumes.skip(before).toList();
          expect(outgoing, isNotEmpty);
          expect(
            outgoing,
            everyElement(lessThanOrEqualTo(level(-10, user) + 0.00001)),
          );
          // Both songs are -10 dB: the pair of a ramp step adds up to one.
          expect(
            rig.player.volume + deck.volume,
            closeTo(level(-10, user), 0.00001),
          );
          edit.complete();
          await removed;
          await skip;
        });
      }
    }
  });
}
