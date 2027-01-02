import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:crypto/crypto.dart';
import 'package:audio_session/audio_session.dart';
import 'package:dio/dio.dart' show Dio;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_media_kit/mediakit_player.dart'
    show MediaKitPlayer, UnopenedFileException;
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/utils/notifications/notification_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/scrobble_threshold.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/daos/history_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/daos/match_flow_dao.dart';
import 'package:navis/src/database/daos/playlist_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/daos/star_sync_dao.dart';
import 'package:navis/src/database/tables/schema_enums.dart' as schema;
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/auto/data/android_auto_browse_notifier.dart';
import 'package:navis/src/features/auto/data/auto_media_tree_service.dart';
import 'package:navis/src/features/auto/domain/android_auto_constants.dart';
import 'package:navis/src/features/player/data/crossfade_pair_rule.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/cache/data/rolling_cache_sidecar_downloader.dart';
import 'package:navis/src/features/integrations/domain/integration_artwork.dart';
import 'package:navis/src/features/integrations/data/integration_call_recorder.dart';
import 'package:navis/src/features/player/data/real_time_projection_audio_handler.dart';
import 'package:navis/src/features/player/data/cached_audio_extent.dart';
import 'package:navis/src/features/player/data/playback_anomaly_recorder.dart';
import 'package:navis/src/features/player/data/playback_art_cache.dart';
import 'package:navis/src/features/player/data/android_system_art.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navis/src/features/player/data/playback_navigation_intent.dart';
import 'package:navis/src/features/player/data/playback_startup_trace.dart';
import 'package:navis/src/features/player/data/playback_transport_trace.dart';
import 'package:navis/src/features/player/data/listenbrainz_feedback_service.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/data/seek_preview_request.dart';
import 'package:navis/src/features/player/data/radio_metadata_service.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';
import 'package:navis/src/features/player/data/linux_mpris_bridge.dart';
import 'package:navis/src/features/player/data/navis_shuffle_order.dart';
import 'package:navis/src/features/equalizer/data/eq_platform_support.dart';
import 'package:navis/src/features/player/data/windows_smtc_bridge.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/diagnostics_build_gate.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/utils/genre_key.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/network_usage_meter.dart';
import 'package:rxdart/rxdart.dart';

export 'package:navis/src/features/player/data/crossfade_pair_rule.dart'
    show crossfadePairAllowed;

part 'navis_playback_handler_contract.dart';
part 'navis_playback_rules.dart';
part 'navis_audio_handler_bootstrap.dart';
part 'navis_playback_lanes.dart';
part 'navis_audio_handler_support.dart';
part 'navis_queue_window.dart';
part 'navis_audio_handler_media_session.dart';
part 'navis_audio_handler_diagnostics.dart';
part 'navis_audio_handler_radio.dart';
part 'navis_audio_handler_cache.dart';
part 'navis_audio_handler_recovery.dart';
part 'navis_audio_handler_seek_preview.dart';
part 'navis_audio_handler_navigation.dart';
part 'navis_audio_handler_queue_editing.dart';
part 'navis_audio_handler_queue_loading.dart';
part 'navis_audio_handler_queue_window.dart';
part 'navis_audio_handler_persistence.dart';
part 'navis_audio_handler_android_auto.dart';
part 'navis_audio_handler_crossfade.dart';

/// Produces queue identities without replacing an explicitly supplied remote
/// source with a locally reconciled match.
@visibleForTesting
List<String> navisQueueSourceIds(
  Iterable<SongsTableData> songs, {
  required String Function(String songId) canonicalize,
}) {
  return <String>[
    for (final song in songs) song.isExternal ? song.id : canonicalize(song.id),
  ];
}

class NavisAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler
    implements
        NavisPlaybackHandler,
        OutputSwitchingHandler,
        PlaybackStartupObserver,
        QueueBatchEditor {
  new({
    required this._libraryDao,
    required AppSettingsDao? appSettingsDao,
    required this._playlistDao,
    required this._playQueueDao,
    required this._matchFlowDao,
    required this._historyDao,
    required this._sourceResolver,
    required this._readApiClient,
    this._readPlaylistViewer,
    required this._rollingCacheManager,
    required this._readRollingCacheBudgetBytes,
    required this._scrobbleService,
    required this._listenBrainzFeedbackService,
    required this._readRuntimeSettings,
    required this._starSyncDao,
    this._damage,
    this.reconcileNetwork,
    this.checkDeviceConnected,
    Stream<void>? recoveredNetwork,
    double initialVolume = 1.0,
    NetworkUsageReporter? reportNetworkUsage,
    Future<File?> Function(String coverArtId)? readPermanentArtwork,
    CoverArtHttpFileService? artworkFileService,
    this._reportRollingCacheActivity,
    required this._startPersonalRadio,
    this._onPersonalRadioQueueEnd,
    this._onAndroidAutoQueueReplace,
    required Future<void> Function(String) startPreferredMix,
    required Future<void> Function(String) togglePreferredMix,
    this._readRadioMetadataAllowed,
    this._readRadioPlaybackAllowed,
    this._readRadioArtworkAllowed,
    this._createRadioMetadataDio,
    NavisPlayer? player,
    RollingCacheSidecarDownloader? sidecarDownloader,
    this._adjustmentCapabilities,
    this._replayGainInPipelineOverride,
    EqCapabilities? equalizerCapabilities,
    this._crossfadePlayerFactory,
    this._playerFactory,
    this._queueWindow = const NavisQueueWindow(),
    this._timeouts = const NavisPlaybackTimeouts(),
    @visibleForTesting this.desktopRuntimeOverride,
    @visibleForTesting this.iosRuntimeOverride,
    math.Random? shuffleRandom,
  }) : _sidecarDownloader =
           sidecarDownloader ?? RollingCacheSidecarDownloader(),
       _shuffleRandom = shuffleRandom ?? math.Random(),
       _injectedEqualizerCapabilities = equalizerCapabilities,
       _userVolume = initialVolume.isFinite
           ? initialVolume.clamp(0.0, 1.0)
           : 1.0,
       _reportNetworkUsage = reportNetworkUsage,
       _preferredMixCallback = startPreferredMix,
       _preferredMixToggleCallback = togglePreferredMix,
       // A local cover file for the system media controls: Android's
       // bitmap, and MPRIS and SMTC art without the credential-bearing URL.
       _artCache = _isAndroidRuntime || _isLinuxRuntime || _isWindowsRuntime
           ? PlaybackArtCache(
               reportNetworkUsage: reportNetworkUsage,
               readPermanentArtwork: readPermanentArtwork,
               fileService: artworkFileService,
             )
           : null {
    final runtime = _readRuntimeSettings();
    _desiredEqualizer = runtime.equalizer ?? EqConfiguration.flat();
    if (player != null) {
      _equalizerPipelineEnabled = equalizerCapabilities?.supported ?? false;
      _player = player;
    } else {
      _equalizerPipelineEnabled = navisEqualizerSupported(
        android: _isAndroidRuntime,
      );
      _player = _buildAudioPlayer(enableEqualizer: _equalizerPipelineEnabled);
    }
    _crossfadeSetting = runtime.crossfadeEnabled;
    _crossfadePlayer = _crossfadeEnabled ? _newCrossfadePlayer() : null;
    _radioMetadataService = _newRadioMetadataService();
    if (_filesCanStream) JustAudioMediaKit.standInForFile = _standInForFile;
    _wirePlayerListeners();
    _queueLane.onDrained = _maybeReleaseTail;
    _queueEmissionCounter = queue.listen((items) {
      _queueEmissionCount++;
      _queueEmittedItemCount += items.length;
    });
    _positionPersistTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(
        _persistSafely(_persistPosition, context: 'periodic position timer'),
      ),
    );
    _cacheMaintenance = _maintainCacheBeforePlayback();
    _networkRecoverySubscription = recoveredNetwork?.listen(
      (_) => _retryNetworkPlayback(),
    );
    _ready = _initialize();
    _startupQueueRestore = _ready
        .then((_) => _restoreQueueAfterStartup())
        .catchError((Object error, StackTrace stack) {
          AppLogger.startup(
            StartupEvent.queueRestoreEnd,
            outcome: StartupOutcome.failure,
          );
          AppLogger.warning(
            'Startup queue metadata unavailable: ${error.runtimeType}',
          );
        });
    unawaited(_startupQueueRestore);
    _autoMediaTreeService = AutoMediaTreeService(
      libraryDao: _libraryDao,
      playlistDao: _playlistDao,
      playQueueDao: _playQueueDao,
      historyDao: _historyDao,
      readApiClient: _readApiClient,
      readDownloadedSongIds: _rollingCacheManager.getPermanentlyCachedSongIds,
      readPlaylistViewer: _readPlaylistViewer,
      readLayout: appSettingsDao == null
          ? null
          : () async => (await appSettingsDao.getSettings())?.androidAutoLayout,
    );
    if (appSettingsDao != null) {
      _androidAutoBrowseNotifier.followLayout(
        appSettingsDao.watchSettings().map((row) => row?.androidAutoLayout),
      );
    }
  }

  final PlaybackAdjustmentCapabilities? _adjustmentCapabilities;

  /// Tests inject the in-pipeline capability the way they inject the backend.
  final bool? _replayGainInPipelineOverride;
  final EqCapabilities? _injectedEqualizerCapabilities;
  final NavisPlayer Function()? _crossfadePlayerFactory;

  /// Builds the main player instead of the platform player (tests).
  final NavisPlayer Function()? _playerFactory;

  /// The deck factory of the output being cast to; null plays on this device.
  /// Every deck the handler builds goes through [_buildAudioPlayer], so a
  /// rebuild (timeout recovery, EQ bypass) keeps the active output.
  NavisPlayer Function()? _outputFactory;

  /// The deck a switch built before it touched anything; the rebuild that
  /// follows takes it once, later rebuilds call [_outputFactory] again.
  NavisPlayer? _prebuiltDeck;
  final NavisPlaybackTimeouts _timeouts;
  @visibleForTesting
  final bool? desktopRuntimeOverride;
  bool get _isDesktopRuntime => desktopRuntimeOverride ?? _isDesktopPlatform;
  @visibleForTesting
  final bool? iosRuntimeOverride;
  bool get _isIosRuntime => iosRuntimeOverride ?? _isIosPlatform;

  /// Whether the latest seek request carries a trace callback (tests).
  /// The registered lock-cache source of [songId] (tests assert it is the one
  /// the player holds).
  @visibleForTesting
  // ignore: experimental_member_use, reason: as above.
  LockCachingAudioSource? debugRegisteredLockCacheSource(String songId) =>
      _lockCacheSources.values
          .where((entry) => entry.songId == songId)
          .firstOrNull
          ?.source;

  /// Whether [songId]'s download finished (tests distinguish the one case a
  /// source may be held without a registry entry).
  @visibleForTesting
  bool debugLockCacheCompleted(String songId) => _cacheCompleted(songId);

  /// The player sources a full queue rebuild of [songIds] would hold, without
  /// applying them (tests pin that a held registered source stays the writer).
  @visibleForTesting
  Future<List<AudioSource>> debugPrepareReplacementSources(
    List<String> songIds,
  ) async => [
    for (final item in await _prepareQueueItems(
      await _libraryDao.getSongsByIds(songIds),
      preferLockCaching: true,
    ))
      item.audioSource,
  ];

  @visibleForTesting
  bool get debugSeekTraceInstalled => _lastSeek?.onStage != null;

  final Future<NetworkReconciliation> Function()? reconcileNetwork;

  /// Device connectivity alone, for third-party hosts that never need the
  /// Navidrome server. Falls back to [reconcileNetwork] when absent.
  final Future<bool> Function()? checkDeviceConnected;
  StreamSubscription<void>? _networkRecoverySubscription;
  Timer? _focusRetryTimer;
  int _focusRetries = 0;
  int? _focusDeniedGeneration;
  bool _audioInterrupted = false;
  AudioSession? _audioSession;
  DateTime? _focusDeniedSince;
  Timer? _networkRetryTimer;
  int _networkRetries = 0;

  /// The song to reload once the network is back, at its position (null:
  /// where the player is). A request that Play or seek armed still applies
  /// if the song plays again without a reload.
  ({
    int generation,
    String songId,
    Duration? position,
    bool autoPlay,
    bool requested,
  })?
  _pendingRemoteRecovery;
  ({int generation, RadioStationMetadata station, DateTime since})?
  _pendingRadioRecovery;
  ({RadioStationMetadata station, DateTime since, DateTime recoveredAt})?
  _radioRecovered;
  bool _radioRecoveryInProgress = false;
  bool _remoteRecoveryWasOffline = false;

  /// The native player reported that its loaded source failed. Unlike the
  /// player's error code, which just_audio keeps on an idle player after
  /// another load, this lasts only until the next load or progress.
  bool _loadedSourceFailed = false;

  /// Desktop: a local file that does not open can stream instead, and the
  /// player's start is waited out. Not on macOS until it ran on a real Mac.
  bool get _filesCanStream => _isDesktopRuntime && !_isMacOSRuntime;

  /// Desktop: the song whose local file did not open, with no stream to stand
  /// in for it. Lasts as long as [_loadedSourceFailed], or until handled.
  String? _unopenedSongId;

  /// One closure: tear-offs of an extension method are never equal.
  late final _standInForFile = _streamForUnopenedFile;

  /// Desktop: the stream that last stood in for a local file.
  _PreparedQueueItem? _standIn;

  /// The last queue apply returned normally, so a failure reported before
  /// its load ends was not surfaced by the load itself.
  bool _loadedSourceApplied = false;

  /// The native source that played when the current load began. A load whose
  /// target is the song already playing must not take that old entry for its
  /// own: only a different entry holding the loading song counts (see
  /// [_loadingSourceInPlayer]).
  IndexedAudioSource? _loadStartSource;

  /// Queue applies (`setAudioSources`) in flight. just_audio swaps in the new
  /// entries and broadcasts them before the platform load finishes, so while
  /// one runs only [_loadedSourceApplied] says the new source is in.
  int _sourceAppliesInFlight = 0;

  /// A failure was reported after the load's source was applied and while
  /// the load still ran; recovery skipped it, so the load end must act.
  bool _failedAfterApply = false;

  /// Automatic failovers since playback last advanced for
  /// [NavisPlaybackTimeouts.healthyPlayback]; [_maxAutoFailovers] is the cap.
  int _autoFailovers = 0;
  Duration _playedSinceFailover = Duration.zero;
  Duration? _advancePosition;
  String? _advanceSongId;
  int? _advanceIndex;
  DateTime? _lastAdvanceAt;

  final LibraryDao _libraryDao;
  final PlaylistDao _playlistDao;
  final PlayQueueDao _playQueueDao;
  final MatchFlowDao _matchFlowDao;
  final HistoryDao _historyDao;
  final PlaybackSourceResolver _sourceResolver;
  final SubsonicApiClient? Function() _readApiClient;
  final String? Function()? _readPlaylistViewer;
  final RollingCacheManager _rollingCacheManager;
  final int Function() _readRollingCacheBudgetBytes;
  final ScrobbleService _scrobbleService;
  final ListenBrainzFeedbackService _listenBrainzFeedbackService;
  final PlaybackRuntimeSettings Function() _readRuntimeSettings;
  final StarSyncDao _starSyncDao;
  final NetworkUsageReporter? _reportNetworkUsage;
  final void Function(RollingCacheActivity activity)?
  _reportRollingCacheActivity;
  final Future<bool> Function(bool autoPlay, {bool Function()? isCurrent})
  _startPersonalRadio;
  final void Function(({int index, String songId})? queueEndSkip)?
  _onPersonalRadioQueueEnd;

  /// Tells the app layer an Android Auto load is replacing the queue, like
  /// an in-app replacement does, so a running mix session ends.
  final void Function()? _onAndroidAutoQueueReplace;
  late final AutoMediaTreeService _autoMediaTreeService;
  final AndroidAutoBrowseNotifier _androidAutoBrowseNotifier =
      AndroidAutoBrowseNotifier();
  // Only instantiated on Android: downloads cover art to local files so that
  // audio_service can populate METADATA_KEY_ALBUM_ART on the MediaSession,
  // which AAOS uses for the background art behind playback controls.
  final PlaybackArtCache? _artCache;
  late NavisPlayer _player;
  // Diagnostics-only counters; cheap monotonic integers reported through
  // collectPlaybackDiagnostics().
  int _snapshotBroadcastCount = 0;
  int _queueEmissionCount = 0;
  int _queueEmittedItemCount = 0;
  int _timedPlayerOperationCount = 0;
  int _nativeMoveCount = 0;
  StreamSubscription<List<MediaItem>>? _queueEmissionCounter;

  /// Stage timings (ms since phase 2 start) of the latest background queue
  /// fill, exposed through diagnostics. Counts only; no song identities.
  Map<String, Object?>? _lastQueueFill;

  /// Diagnostics-only ring buffer of native transport events.
  late final PlaybackTransportTrace _transportTrace =
      _sourceResolver.transportTrace ?? PlaybackTransportTrace();
  ({ProcessingState state, bool playing, int? index})? _tracedPlayerState;
  // The player re-emits its index with every event; trace only changes (and
  // the first announcement after each source load).
  (int?, String?)? _tracedNativeIndex;
  (String, int?)? _tracedCurrentSong;
  int _queueFillResolveMs = 0;
  int _queueFillNativeMs = 0;
  int _queueFillBatches = 0;

  /// Persistence-lane operations that ran for at least 500 ms (diagnostics).
  final List<Map<String, Object?>> _slowPersistence = <Map<String, Object?>>[];
  int _persistOperationCount = 0;
  int _persistRunMs = 0;
  final Map<String, int> _persistContextCounts = <String, int>{};
  bool _equalizerPipelineEnabled = false;

  /// Android float PCM output (#1428), off unless the build sets
  /// `NAVIS_FLOAT_OUTPUT`. Off for the rest of the session once a float failure
  /// escaped the native fallback (`_rebuildPlayerWithoutFloatOutput`).
  bool _floatOutputEnabled = const bool.fromEnvironment('NAVIS_FLOAT_OUTPUT');
  int? _radioStartApplying;

  /// A float or EQ engine failure the native player reported after its queue
  /// apply resolved (Media3 holds an AudioTrack init failure for 200 ms) while
  /// a load was still running; the load end recovers it.
  ({Object error, NavisPlayer player})? _lateDspFailure;

  bool? _debugAndroidRuntime;

  /// The player the last DSP recovery built. A further DSP failure on it is not
  /// recovered again (one recovery per player generation): it takes the
  /// ordinary failure handling, so a failure that repeats cannot loop.
  NavisPlayer? _dspRecoveredPlayer;

  final StreamController<PlaybackSnapshot> _snapshotController =
      StreamController<PlaybackSnapshot>.broadcast();
  final StreamController<TransportVisualCue> _transportVisualCueController =
      StreamController<TransportVisualCue>.broadcast();

  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<PlaybackBufferState> _bufferStateController =
      StreamController<PlaybackBufferState>.broadcast();

  final StreamController<void> _radioStreamErrorController =
      StreamController<void>.broadcast();
  final StreamController<QueueSongsDropped> _droppedSongsController =
      StreamController<QueueSongsDropped>.broadcast();
  final StreamController<PlaybackSelectionDroppedException>
  _selectionStallController =
      StreamController<PlaybackSelectionDroppedException>.broadcast();
  final StreamController<PlaybackLoadFailure> _loadFailureController =
      StreamController<PlaybackLoadFailure>.broadcast();

  /// Materialised queue: mirrors the native player's playlist one to one.
  final _RevisionedList<MediaItem> _queueItems = _RevisionedList<MediaItem>();

  /// The album ids Smart ReplayGain saw next to each song, by song id, frozen
  /// at the song's start so a queue edit cannot make the level jump mid-song.
  /// See `_smartNeighbourAlbums` for when an entry is dropped.
  final Map<String, ({String? prev, String? next})> _smartNeighbours =
      <String, ({String? prev, String? next})>{};

  /// The pair behind the level last sent to native for each queue entry (its
  /// source object, so a song queued twice has two records): with the source,
  /// or in an update push. A song's start freezes the heard entry's pair
  /// instead of re-reading the queue, so an edit that lands between the push
  /// and the start cannot make the display disagree with what plays. Dropped
  /// with the source.
  final Expando<({String? prev, String? next})> _pushedSmartNeighbours =
      Expando<({String? prev, String? next})>('pushedSmartNeighbours');

  /// A live ReplayGain settings change that a load or a cross-fade held back;
  /// the next volume write that goes through sends it.
  bool _replayGainLivePending = false;

  /// The ReplayGain mode of the last settings pass, so only a change of it
  /// drops the frozen Smart decisions.
  String? _appliedReplayGainMode;

  /// Songs queued after [_queueItems] that the native player does not hold
  /// yet; released in pages as playback approaches them.
  final _RevisionedList<_DeferredQueueEntry> _deferredTail =
      _RevisionedList<_DeferredQueueEntry>();

  /// Played songs before [_queueItems] that the native player no longer
  /// holds (released from it to keep it small). The logical queue is
  /// head + materialised + tail, so a logical index is the native index plus
  /// the head's length; a queue replacement always starts with no head.
  final _RevisionedList<_DeferredQueueEntry> _deferredHead =
      _RevisionedList<_DeferredQueueEntry>();

  /// The caller's rows for remote songs that are, or were, materialised,
  /// so a remote song moved back into [_deferredTail] keeps its own row
  /// instead of being re-read by id (which misses it, or finds the local
  /// song it was matched to). Pruned to the materialised queue as it grows.
  final Map<String, SongsTableData> _remoteRows = <String, SongsTableData>{};

  /// The user's shuffle. Navis owns the order: the logical queue is always
  /// the play order and native shuffle is never enabled, because native
  /// shuffle orders only what the player holds (so it cannot shuffle a
  /// deferred tail), and media_kit reorders mpv's playlist behind just_audio.
  bool _shuffleEnabled = false;
  Future<void>? _nextShufflePass;

  /// While [_shuffleEnabled], the queue's unshuffled order as last recorded;
  /// reconciled with later edits by [reconcileOriginalRanks] when it is
  /// needed (turning shuffle off, saving the queue).
  List<String>? _originalOrder;
  final math.Random _shuffleRandom;
  final NavisQueueWindow _queueWindow;
  List<String>? _logicalIdsCache;
  int _logicalIdsQueueRevision = -1;
  int _logicalIdsTailRevision = -1;
  int _logicalIdsHeadRevision = -1;

  /// The user's repeat mode. The native player loops only once nothing is
  /// deferred; wrapping earlier would skip the deferred songs.
  LoopMode _desiredLoopMode = LoopMode.off;
  int _tailReleaseCount = 0;
  int _tailReleasedSongCount = 0;
  int _tailDroppedSongCount = 0;
  int _tailReleaseFailures = 0;
  DateTime? _tailReleaseRetryAt;
  List<String>? _pendingLogicalQueueSongIds;
  List<SongsTableData>? _pendingLogicalQueueSongs;

  /// Counts Clear queue, which empties the lists at once: a native edit that
  /// returns after one must not write them.
  int _queueClears = 0;

  /// The queue was cleared, but the player and the saved queue may still hold
  /// it: a newer command overtook that work.
  bool _clearOwed = false;

  /// Cleared with nothing listed since: what the player or the disk still
  /// holds is not the queue.
  bool get _clearedEmpty => _clearOwed && !_hasQueue;
  MediaItem? _currentMediaItem;

  /// A new queue that has not listed yet. It affects what is shown only;
  /// saves read the listed queue.
  _IncomingQueue? _incoming;

  /// Counts the incoming queues that listed with their own modes.
  int _incomingModeListings = 0;

  /// Open while a new queue's rows are read, before its lane job.
  /// False once another selection takes over.
  Completer<bool>? _incomingReads;

  /// The start row of a listed new queue whose first song has not loaded: the
  /// queue is there, at 0:00, whatever the player still reports.
  int? _unlandedRow;

  /// The queue a new one (`by`, its one song) replaced, to `relist` if the new
  /// one's start fails, and then to carry on with its open listen. Dropped once
  /// a load lands.
  ({
    String by,
    void Function() relist,
    void Function() resumeListen,
    Map<String, bool> likes,
  })?
  _replacedQueue;

  /// The song ids last written to the saved queue, null while its songs may
  /// differ from the listed ones: a place is then never saved without them.
  /// The stored list can still hold more: see `_storedRow`.
  List<String>? _savedQueueIds;
  NavisQueueReplacementMetadataAnchor? _queueReplacementMetadataAnchor;

  /// The song a queue reload is loading into the active player; it sets the
  /// ReplayGain level of every volume write until the load returns.
  MediaItem? _reloadingItem;

  /// The ReplayGain factor last written for the song that sounds. While a load
  /// has not landed the queue already names the next song, so writes keep this
  /// one. Only a write for a landed song raises it ([_writeActiveVolume]).
  double _heldGain = 1;

  /// A rebuilt player whose volume write has not landed. A load on it writes
  /// the level of the song it starts at first (silence when the source names
  /// none), and fails if that hangs too.
  NavisPlayer? _unlevelledPlayer;

  /// Pins the playing song to its new row while a native queue edit has not
  /// yet reported the shifted index. Separate from the replacement anchor,
  /// which also means "a replacement is loading".
  NavisQueueReplacementMetadataAnchor? _reorderMetadataAnchor;

  /// The native index before the edit that set [_reorderMetadataAnchor].
  int? _reorderStaleIndex;

  /// Runs while a pinned edit may still report rows it only passes: media_kit
  /// moves the index one song at a time, during a removal and after an insert.
  Timer? _reorderStepsTimer;

  /// A repair's removal is running: the anchor holds whatever row is reported.
  bool _rowSwapInFlight = false;

  _SeekPreview? _seekPreview;
  Timer? _seekPreviewExpiry;

  PlaybackSnapshot _snapshot = const PlaybackSnapshot.idle();
  PlaybackBufferState _bufferState = const PlaybackBufferState.idle();
  // The player's own buffered position, before the cache is taken into
  // account for the seek bar line. Deadline logic reads the player directly.
  Duration _playerBufferedPosition = Duration.zero;
  // The exact cached time read from the current song's partial download
  // file, at most once a second (see [_probeCachedExtent]).
  _CachedExtentProbe? _cachedExtent;
  int _cachedExtentProbeCount = 0;

  /// Reads how much audio a partial file holds; a seam for tests.
  @visibleForTesting
  Future<Duration?> Function(String path) cachedExtentReader =
      readCachedAudioExtent;

  /// The pace of the exact-extent probe: at most one read per interval, and
  /// the trailing re-probe after it. A seam for tests.
  @visibleForTesting
  Duration cachedExtentInterval = const Duration(seconds: 1);

  // The one-shot trailing probe (see [_armCachedExtentTimer]).
  Timer? _cachedExtentTimer;

  @visibleForTesting
  bool get cachedExtentTimerActive => _cachedExtentTimer?.isActive ?? false;

  // Where the player's buffered range starts after the user's seek within the
  // current queue occurrence. A native loop or another song drops it.
  ({String songId, Duration position})? _playerRangeStart;
  // Songs whose rolling-cache download finished, until another song plays.
  final Set<(String songId, String path)> _completedCacheFiles = {};
  // Songs whose desktop sidecar finished: their queue entry still holds the
  // stream and is swapped for the cached file (#685). Not the set above, which
  // follows the current song and the Android lock cache.
  final Set<String> _fileSwapPending = <String>{};
  // While a navigation's inline sidecar swap runs: the song the player is on.
  // The published current song is the provisional target, which a reload after
  // a native timeout in the swap must not follow (the navigation seeks).
  String? _sidecarSwapPlayingId;
  Timer? _positionPersistTimer;
  late final Future<void> _ready;
  late final Future<void> _startupQueueRestore;
  Future<void>? _cacheMaintenance;
  int? _restoredQueueIndex;
  Duration _restoredQueuePosition = Duration.zero;

  /// The row, and position while paused, that
  /// [_NavisPersistence._savePlaceIfChanged] last asked to save.
  (int?, Duration?)? _requestedPlace;
  Future<bool>? _prepareQueueForUserPlayInFlight;
  Future<void>? _deferredQueueRestoreRetry;
  final NavisSupersedingLane _queueLane = NavisSupersedingLane();
  int _queueEditSequence = 0;
  bool _offsetRepairInFlight = false;

  /// Edits waiting at the back of the queue lane for a load to finish.
  final Set<int> _requeuedQueueEdits = <int>{};

  /// Queue edits asked for and not yet applied, and the queue as the last one
  /// leaves it. Null when that is not known.
  int _openQueueEdits = 0;
  List<String>? _queueAfterEdits;
  final _seekLane = NavisSupersedingLane();
  final _playbackLane = _SerializationLane();
  final PlaybackNavigationIntent _navigationIntent = PlaybackNavigationIntent();
  DateTime? _navigationIssuedAt;
  int _navigationSupersededCount = 0;
  int _navigationCompletedCount = 0;
  int _navigationTimeoutCount = 0;
  int? _navigationInFlightRevision;

  /// Whether playback was wanted before the song loads (navigations, new
  /// queues and stations) that have not landed yet. Null when none is waiting
  /// to land, or Play or Pause was pressed since: the latest intent then
  /// stands.
  bool? _wantedBeforeLoad;
  String _queueRestoreOutcome = 'not_attempted';

  /// The database's proven damage, or null (no gate): startup restores stand
  /// down while it is set and the repair page owns the database.
  final ValueListenable<DatabaseDamage?>? _damage;

  /// Whether the restore must stand down ([error] given: that failure is the
  /// damage surfacing); the outcome stays retryable until the damage clears.
  bool _standDownForDamage([Object? error]) {
    final damage = _damage;
    if (damage == null || !databaseStandsDown(damage, 'queue restore', error)) {
      return false;
    }
    _queueRestoreOutcome = 'deferred_damage';
    return true;
  }

  bool get _restoreDeferred =>
      _queueRestoreOutcome == 'deferred_auth' ||
      _queueRestoreOutcome == 'deferred_damage';

  /// Why the latest restore was deferred, and how many deferred restores
  /// were retried (diagnostics only; resolver messages carry no identities).
  String? _queueRestoreDeferredReason;
  int _queueRestoreRetryCount = 0;
  int _transportGeneration = 0;
  bool? _latestExplicitTransportPlaying;
  _PendingSeek? _pendingSeek;
  ({MediaItem item, IndexedAudioSource source, bool playing, bool sourceReady})?
  _prematureTranscodeDeparture;
  ({
    int index,
    IndexedAudioSource source,
    MediaItem item,
    Duration position,
    DateTime updateTime,
  })?
  _transcodeEndOccurrence;
  DateTime? _transcodeEndInvalidatedAt;
  DateTime? _lastPositionEmitAt;
  _PendingSeek? _lastSeek;
  int _seekRevision = 0;
  int? _quietStopLoadGeneration;
  bool get _quietStopInProgress =>
      _quietStopLoadGeneration == _activeLoadGeneration;
  bool _seekFailureBlocksRecovery = false;
  // Where the failed seek left playback; normal progress past it lifts the
  // block above.
  Duration? _seekFailurePosition;
  Timer? _transportPersistTimer;
  Timer? _queueItemsPersistTimer;
  String? _queueItemsPersistContext;
  DateTime? _queueItemsPersistFirstScheduledAt;
  Future<void> _persistTail = Future<void>.value();
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  StreamSubscription<void>? _becomingNoisySubscription;
  StreamSubscription<PlaybackEvent>? _playbackEventSubscription;
  StreamSubscription<int?>? _currentIndexSubscription;
  StreamSubscription<PositionDiscontinuity>? _positionDiscontinuitySubscription;
  StreamSubscription<bool>? _shuffleModeSubscription;
  StreamSubscription<LoopMode>? _loopModeSubscription;
  StreamSubscription<Duration>? _activePositionSubscription;
  StreamSubscription<Duration>? _bufferedPositionSubscription;
  final Map<String, int> _cacheReceivedBytes = <String, int>{};
  final Map<String, StreamSubscription<double>> _cacheProgressSubscriptions =
      <String, StreamSubscription<double>>{};
  // The registration of a finished lock-cache download, by song: a cut
  // recovery waits for it before evicting the file (#527).
  final Map<String, Future<void>> _pendingRollingRegistrations =
      <String, Future<void>>{};
  final Map<String, RollingCacheActivity> _rollingCacheActivities =
      <String, RollingCacheActivity>{};
  // When each song's cache download last received bytes.
  // Observed lock-cache sources by cache path, so a download the player has
  // moved on from can be stopped.
  // ignore: experimental_member_use, reason: LockCachingAudioSource is the intended just_audio cache primitive for rolling cache playback.
  final Map<String, ({String songId, LockCachingAudioSource source})>
  _lockCacheSources =
      // ignore: experimental_member_use, reason: as above.
      <String, ({String songId, LockCachingAudioSource source})>{};

  final Set<String> _lockCachingBypassedSongIds = <String>{};
  final List<Map<String, Object?>> _seekDiagnosticsEvents =
      <Map<String, Object?>>[];
  static const int _maxSeekDiagnosticsEvents = 32;
  // Observe-only recorder of unexplained position moves (see its docs).
  late final _anomalies = PlaybackAnomalyRecorder(header: _anomalyHeader);
  final RollingCacheSidecarDownloader _sidecarDownloader;
  final Map<String, SongsTableData> _sidecarSongsById =
      <String, SongsTableData>{};

  /// The credential-bearing stream URL of each sidecar cache file: by file, so
  /// a URL of one quality is never written into the file of another.
  /// Kept here, not in [MediaItem.extras], which audio_service publishes to
  /// the platform media session.
  final Map<String, Uri> _sidecarStreamUris = <String, Uri>{};

  /// The current-to-next song pair whose next-song warm was last attempted.
  String? _sidecarChainKey;

  /// Only the failed pair waits before retrying; a skip can warm a new pair.
  (String, DateTime)? _sidecarChainRetry;

  /// The lock-cache download the Android next-song warm started.
  ({String songId, String path})? _lockCacheWarm;

  /// Identifies that warm's `prefetch()` while it is still starting.
  Object? _lockCacheWarmStart;
  final Map<String, String> _songIdentityAliases = <String, String>{};
  Timer? _remotePlaybackStallTimer;
  // Starvation watchdog: one deadline timer per `generation:songId` key; once
  // it elapses the song is overdue and the next buffering event recovers.
  Timer? _starvedStreamTimer;
  String? _starvedKey;
  bool _starvedOverdue = false;
  String? _remotePlaybackStallSongId;
  Duration? _remotePlaybackStallPosition;
  Duration? _remotePlaybackStallBufferedPosition;
  bool _remotePlaybackRecoveryInProgress = false;

  /// The row an add to an ended queue is starting, while that seek is
  /// unanswered.
  ({MediaItem item, int transport, Object seek})? _insertStart;

  /// An add to a playing queue is inserting and has yet to start its row.
  bool _insertStartsRow = false;
  final Set<String> _remotePlaybackRecoveryAttempts = <String>{};
  final Set<String> _firstByteAllowanceUsed = <String>{};
  bool _isDucked = false;
  // The most-recently requested user volume (0–1). Used as the reference level
  // for ducking and crossfade restoration so track changes never override the
  // user's chosen volume.
  double _userVolume;
  int? _interruptedTransportGeneration;
  RealTimeProjectionAudioHandler? _systemProjection;
  bool _gaplessEnabled = true;
  MediaItem? _activeScrobbleItem;
  int? _activeScrobbleIndex;
  String? _activeScrobbleSongId;
  String? _activeScrobbleSessionKey;
  bool _sentNowPlayingScrobble = false;
  bool _sentSubmissionScrobble = false;

  /// Set while the current listen is a repeat of a submitted one (a loop, a
  /// restart, a seek to the start): the sum of its seek jumps, so that only
  /// time really heard makes it count again.
  Duration? _scrobbleReplaySkipped;

  /// When the player last stamped its position during the current listen.
  DateTime? _scrobbleClock;

  /// Set while a new listen still runs on the previous song's stamp: an
  /// iPhone names the next song first and corrects its position within a
  /// second. The deadline is there because other players may never re-stamp.
  DateTime? _scrobbleClockStaleUntil;

  /// Where the last run left its song. Past the threshold, that listen was
  /// submitted before the restart. Forgotten once used, or once another listen
  /// starts.
  ({String songId, Duration position})? _restoredListen;

  // ── Cross-fade state ──────────────────────────────────────────────────────
  /// The user's cross-fade setting; [_crossfadeEnabled] is what the active
  /// deck can do with it.
  bool _crossfadeSetting = false;

  /// A remote deck has no second deck to fade with, so the effective state is
  /// re-derived from whichever deck is active (a rebuild may swap it).
  // A rendering remote deck reports `crossfade` too (its fade is baked into
  // the files it serves), but the local two-deck fade must never run on it.
  bool get _crossfadeEnabled =>
      _crossfadeSetting && !_remoteDeck && _player.capabilities.crossfade;

  /// What a rendering remote deck is told about the setting (null = off).
  CrossfadeSpec? get _crossfadeSpec => _crossfadeSetting
      ? CrossfadeSpec(
          duration: Duration(seconds: _crossfadeDurationSeconds),
          type: _crossfadeType,
        )
      : null;
  bool _crossfadeLocalOnlyDeck = false;
  String? _crossfadeLastFailure;
  String? _crossfadeDisabledReason;
  int _crossfadeDurationSeconds = 5;
  String _crossfadeType = 'normal';
  static const Duration _crossfadePrepareLeadTime = Duration(
    milliseconds: 1800,
  );
  static const double _volumeNoopEpsilon = 0.01;
  NavisPlayer? _crossfadePlayer;
  Timer? _crossfadeFadeTimer;
  Timer? _crossfadeFallbackTimer;
  bool _isCrossfading = false;
  bool _crossfadeHandoffInProgress = false;

  /// The deck fading out and the song it was playing when the fade began.
  ({NavisPlayer deck, NavisResolvedQueueMetadata from})? _crossfadeOutgoing;

  /// The index event of the outgoing deck's mid-fade advance was withheld from
  /// the UI; a cancelled fade replays it.
  bool _crossfadeIndexSuppressed = false;

  /// Length of the running ramp: the configured fade, or less when the
  /// outgoing song had less time left.
  int _crossfadeRampMs = 0;
  Future<void>? _crossfadeCompletionFuture;
  StreamSubscription<Duration>? _crossfadePositionSub;
  int _crossfadeSessionToken = 0;
  int? _crossfadeActiveTransitionId;
  int? _crossfadePrewarmLatencyMs;
  DateTime? _crossfadeFadeStartedAt;

  /// Cross-fade outcomes by metric phase, for diagnostics.
  final Map<String, int> _crossfadePhaseCounts = <String, int>{};

  /// Where the latest seek or stall recovery is, for diagnostics.
  String? _recoveryStage;

  /// The playing entry whose transition could not be prepared: it ends
  /// gaplessly rather than reloading the deck on every position tick.
  ({int index, String songId})? _crossfadeFailedFrom;
  int _transportVisualCueToken = 0;

  /// The queue index of the track loaded on `_crossfadePlayer`.
  int? _crossfadeTargetIndex;

  /// Non-null while a radio stream is active.
  RadioStationMetadata? _radioStation;

  /// Manages ICY / Azuracast metadata polling for radio streams.
  late RadioMetadataService _radioMetadataService;

  /// Whether a station's now-playing artwork may be shown and published to
  /// the OS media session now: the user's own server always, an external host
  /// only while radio metadata and the host's service are allowed. Null
  /// refuses all. AudioService fetches whatever `artUri` it is given with its
  /// own unguarded cache, so only URLs this accepts are ever published.
  final bool Function(Uri uri)? _readRadioArtworkAllowed;

  /// Missing callbacks allow playback for standalone handlers.
  final bool Function(Uri stream)? _readRadioPlaybackAllowed;

  final bool Function()? _readRadioMetadataAllowed;
  final Dio Function()? _createRadioMetadataDio;

  Future<void>? _playerDisposalFuture;
  bool _disposeHandlerStarted = false;
  Future<void>? _disposeHandlerFuture;
  Duration get _playerLoadTimeout => _timeouts.load;
  Duration get _remotePlaybackStallTimeout => _timeouts.remoteStall;
  Duration get _seekBufferingRecoveryTimeout => _timeouts.seekBufferingRecovery;
  Duration get _playerResetTimeout => _timeouts.reset;
  Duration get _playerControlTimeout => _timeouts.control;
  static const _supersededSeekGrace = Duration(milliseconds: 250);
  int _loadGeneration = 0;
  int _activeLoadGeneration = 0;
  String? _loadingSongId;
  String? _lastFailedSongId;
  bool _isLoading = false;

  /// Set when a navigation's cold remote warm-up starts (issue #653). While
  /// the load that owns it has not put its source in the player
  /// ([_warmMuted]) the playing deck is silent, pinned to the song it plays
  /// and reported as loading: the old song must not play under the new title
  /// or run into its end. Cleared by [_completeQueueLoad] and by a
  /// supersession that is not itself a load.
  bool _warmMuteArmed = false;

  /// The one in-flight prefetch of the next cold remote song (issue #653),
  /// and every song already prefetched ([_remotePrefetched]: one attempt per
  /// song). A prefetch is never cancelled, only [disposeHandler] closes it.
  _RemotePrefetch? _remotePrefetch;
  final Set<String> _remotePrefetched = <String>{};

  /// Songs whose prefetch answered less than [remoteSettleDelay] ago, each
  /// with the timer that re-syncs the next-song chain when it elapses.
  final Map<String, Timer> _remoteSettling = <String, Timer>{};
  final List<PlaybackStartupTrace> _startupTraces = <PlaybackStartupTrace>[];
  PlaybackStartupTrace? _activeStartupTrace;
  int _nextStartupAttempt = 0;

  /// Bumped by every user playback action (a list tap, skip, pause, stop,
  /// clear, radio), never by automatic recovery or natural advance, so a
  /// dropped tap is only retried while no newer user intent exists.
  int _userPlaybackIntent = 0;

  /// What a person did that outranks a command from the car still being looked
  /// up: Pause, Stop, Clear, or a selection of their own.
  int _carOverrides = 0;

  /// Commands that arrived from the car, and the newest of them that reached a
  /// load, see [_carOvertaken].
  int _carArrivals = 0;
  int _carLoaded = 0;

  /// Set while the station started here is queued: its selection is no tap.
  bool _ownRadioSelection = false;

  /// The song whose phase 1 started last, for the dropped-tap check.
  String? _phase1StartedSongId;

  /// The song whose phase 1 began last (before its load), for the stall check.
  String? _phase1BeganSongId;

  /// Why the last queue replacement ended without reaching phase 1.
  String? _queueDropReason;

  /// Called before provisional remote-song persistence begins.
  @override
  int beginPlaybackSelection(
    String songId, {
    required bool isExternal,
    SongsTableData? song,
  }) {
    _userPlaybackIntent++;
    if (!_ownRadioSelection) _carOverrides++;
    _ownRadioSelection = false;
    final trace = _beginStartupTrace(songId, isExternal: isExternal);
    if (song != null) {
      // Keep radio alive until persistence hands the replacement to the queue
      // loader. A failed provisional write has not changed the playing source.
      _pendingLogicalQueueSongs = [song];
      _navigationIntent.reset();
      _admitLoadIntent(shouldPlay: true);
      _cancelCrossfade();
      // The song is not queued yet: edits and saves made meanwhile act on the
      // queue as it is, at the song it is on.
      final place = _listedPlace;
      _endIncomingReads(sameQueue: false);
      _supersedeQueueWork(
        isLoading: true,
        loadingSongId: songId,
        incoming: _IncomingQueue(over: place),
      );
      _setQueueReplacementMetadataAnchor(
        expectedIndex: place.row ?? 0,
        mediaItem: _mediaItemForSong(song),
      );
      _setCurrentMediaItem(_queueReplacementMetadataAnchor!.mediaItem);
      _emitSnapshot();
    }
    return trace.attempt;
  }

  /// Records a safe stage name; no media identity is exposed in diagnostics.
  @override
  void notePlaybackSelectionStage(int attempt, String stage) {
    final trace = _activeStartupTrace;
    if (trace?.attempt == attempt) {
      trace?.mark(stage);
      if (stage == 'provisionalPersistenceFailed' &&
          trace?.awaitingHandler == true &&
          _loadingSongId == trace?.songId) {
        _abandonQueueReplacement(
          _activeLoadGeneration,
          loadingSongId: trace?.songId,
        );
        // A dead station that is still wanted reconnects now: its reconnect
        // waited for this load, or the tap dropped it.
        if (_radioStation != null &&
            _requestedPlaying &&
            (_player.processingState == ProcessingState.idle ||
                _player.processingState == ProcessingState.completed)) {
          _networkRetryTimer?.cancel();
          _beginRadioRecovery(reason: 'newer load failed');
        }
      }
    }
  }

  @override
  void notePlaybackReplacement() => _carOverrides++;

  @override
  bool isPlaybackSelectionCurrent(int attempt) =>
      _activeStartupTrace?.attempt == attempt &&
      _activeStartupTrace?.awaitingHandler == true;

  @override
  PlaybackSnapshot get snapshot => _snapshot;

  @override
  Stream<PlaybackSnapshot> get snapshotStream => _snapshotController.stream;

  @override
  Stream<TransportVisualCue> get transportVisualCueStream =>
      _transportVisualCueController.stream;

  @override
  Stream<void> get radioStreamErrorStream => _radioStreamErrorController.stream;

  @override
  Stream<PlaybackLoadFailure> get loadFailureStream =>
      _loadFailureController.stream;

  @override
  Stream<QueueSongsDropped> get droppedSongsStream =>
      _droppedSongsController.stream;

  @override
  Stream<PlaybackSelectionDroppedException> get selectionStallStream =>
      _selectionStallController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  PlaybackBufferState get bufferState => _bufferState;

  @override
  Stream<PlaybackBufferState> get bufferStateStream =>
      _bufferStateController.stream;

  @override
  MediaItem? get currentMediaItem => _currentMediaItem;

  @override
  Set<String> get rollingCacheProtectedSongIds => _rollingCacheKeepSongIds();

  @override
  ReplayGainDecision? get currentReplayGainDecision =>
      _currentReplayGainDecision;

  /// Whether the backend applies each song's ReplayGain on that song's own
  /// samples (the level travels with the source and later updates are
  /// [setReplayGainLevels] pushes), so the player volume carries none of it.
  /// True on mpv (Linux, Windows and macOS). On Android it follows the EQ processor,
  /// which both decks are built with (every player build sets
  /// [_equalizerPipelineEnabled]), so a rebuild without the processor drops it
  /// for the new players. On iOS it follows the equalizer tap the same way: the
  /// cut is each item's audio-mix volume and the tap carries the boost; a
  /// rebuild without the tap goes back to the Dart cut through the volume.
  @override
  bool get replayGainInPipeline =>
      _replayGainInPipelineOverride ??
      navisReplayGainInPipeline(
        usesMpv: _usesMpv,
        androidProcessor: _usesAndroidNative && _equalizerPipelineEnabled,
        iosTap: _usesIos && _equalizerPipelineEnabled,
      );

  @override
  bool get replayGainBoostSupported => navisReplayGainBoostSupported(
    usesMpv: _usesMpv,
    androidProcessor: _usesAndroidNative && _equalizerPipelineEnabled,
    iosTap: _usesIos && _equalizerPipelineEnabled,
  );

  /// Whether a peak limiter follows the boost (see
  /// [navisReplayGainLimiterSupported]). On mpv it is the probe's answer,
  /// false until a player exists: an early read only under-boosts.
  @override
  bool get replayGainLimiterSupported => navisReplayGainLimiterSupported(
    usesMpv: _usesMpv,
    mpvLimiter: JustAudioMediaKit.replayGainLimiterSupported,
    androidProcessor: _usesAndroidNative && _equalizerPipelineEnabled,
    iosTap: _usesIos && _equalizerPipelineEnabled,
  );

  @override
  Stream<MediaItem?> get mediaItemStream => mediaItem;

  @override
  Future<void> waitUntilReady() => _ready;

  @visibleForTesting
  Future<void> debugWaitForStartupQueueRestore() => _startupQueueRestore;

  // ── Android Auto browse tree ────────────────────────────────────────────

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) => _autoMediaTreeService.getChildren(parentMediaId, options);

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) =>
      _androidAutoBrowseNotifier.streamFor(parentMediaId) ??
      super.subscribeToChildren(parentMediaId);

  @override
  Future<MediaItem?> getMediaItem(String mediaId) =>
      _autoMediaTreeService.getMediaItem(mediaId);

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) => _autoMediaTreeService.search(query, extras);

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    AppLogger.info('Android Auto playFromMediaId mediaId=$mediaId');
    await _runAndroidAutoLoad(
      () => _loadFromMediaId(mediaId, autoPlay: true, ticket: _takeCarTicket()),
      failureMessage: 'Unable to play this item.',
    );
  }

  @override
  Future<void> prepare() async {
    AppLogger.info('Android Auto prepare requested.');
    await _ready;
    await _startupQueueRestore;
    await _restorePersistedQueueForPrepareIfEmpty();
    await _prepareRestoredQueueForTransport();
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  @override
  Future<void> prepareFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    AppLogger.info('Android Auto prepareFromMediaId mediaId=$mediaId');
    await _runAndroidAutoLoad(
      () => _loadFromMediaId(
        mediaId,
        autoPlay: false,
        // Preparing the resume replaces nothing, so it overtakes nothing.
        ticket: mediaId == AutoMediaRoot.resumeQueue
            ? _carTicket
            : _takeCarTicket(),
      ),
      failureMessage: 'Unable to prepare this item.',
    );
  }

  @override
  Future<void> prepareFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    AppLogger.info(
      'Android Auto prepareFromSearch queryLength=${query.length}',
    );
    await _runAndroidAutoLoad(
      () => _loadFromSearch(
        query,
        extras,
        autoPlay: false,
        ticket: _takeCarTicket(),
      ),
      failureMessage: 'No matching music was found.',
    );
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    AppLogger.info('Android Auto playFromSearch queryLength=${query.length}');
    if (!await playFromVoiceSearch(query, extras)) {
      _broadcastAndroidAutoPlaybackError('No matching music was found.');
    }
  }

  /// The shared voice search: Android Auto's [playFromSearch] and the iOS
  /// Siri bridge. A miss or failure returns `false` and never broadcasts an
  /// error state; the caller decides how to report it.
  @override
  Future<bool> playFromVoiceSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    try {
      return await _loadFromSearch(
        query,
        extras,
        autoPlay: true,
        ticket: _takeCarTicket(),
      );
    } on Object catch (error) {
      AppLogger.warning(
        'Android Auto playback request raised ${error.runtimeType}.',
      );
      return false;
    }
  }

  /// Caches [coverArtId]'s cover from [artUri] for the system media
  /// controls and returns the local file, or `null` when there is no cache
  /// on this platform or the download fails.
  Future<String?> cacheSystemArtwork(String coverArtId, Uri artUri) =>
      _artCache?.getOrFetch(coverArtId, _onActiveAddress(artUri)) ??
      Future<String?>.value();

  RemoteVolume? _remoteVolume;
  StreamSubscription<PlaybackState>? _remoteInfoResend;

  @override
  void setRemoteVolume(RemoteVolume? remote) {
    _remoteVolume = remote;
    if (remote != null) {
      // The Android session (re)starts idle -> active and forgets the volume
      // provider, or the first send found the service down: send it again.
      var idle =
          playbackState.value.processingState == AudioProcessingState.idle;
      _remoteInfoResend ??= playbackState.listen((s) {
        final wasIdle = idle;
        idle = s.processingState == AudioProcessingState.idle;
        final info = androidPlaybackInfo.valueOrNull;
        if (wasIdle && !idle && info is RemoteAndroidPlaybackInfo) {
          androidPlaybackInfo.add(info);
        }
      });
    }
    final current = androidPlaybackInfo.valueOrNull;
    if (remote == null) {
      // Local again, but only if the session was ever remote.
      if (current is RemoteAndroidPlaybackInfo) {
        androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
      }
      return;
    }
    final info = RemoteAndroidPlaybackInfo(
      volumeControlType: AndroidVolumeControlType.absolute,
      maxVolume: 100,
      volume: remote.volume,
    );
    if (current != info) androidPlaybackInfo.add(info);
  }

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) async =>
      _remoteVolume?.onSet(volumeIndex);

  @override
  Future<void> androidAdjustRemoteVolume(
    AndroidVolumeDirection direction,
  ) async {
    if (direction.index != 0) _remoteVolume?.onAdjust(direction.index);
  }

  @override
  Future<File?> castArt(MediaItem item) async {
    final artUri = item.artUri;
    final id = artUri == null ? null : coverArtIdOf(artUri);
    if (artUri == null || artUri.scheme == 'file' || id == null || id.isEmpty) {
      return null;
    }
    final cache = _artCache;
    if (cache == null) return null;
    // A TV shows the cover large: try 1200 px first. The variant key misses the
    // permanent-artwork index, so it is fetched from the server; a cold fetch
    // keeps running after the cap and warms the cache for the next track.
    final large = _onActiveAddress(
      artUri.replace(
        queryParameters: {...artUri.queryParameters, 'size': '1200'},
      ),
    );
    // One 2 s budget for the call: the 1200 try gets at most 1.5 s of it and
    // the fallback whatever is left (at least 0.5 s).
    const budget = Duration(seconds: 2);
    const floor = Duration(milliseconds: 500);
    final clock = Stopwatch()..start();
    for (final (key, uri, cap) in [
      ('$id@1200', large, const Duration(milliseconds: 1500)),
      (id, _onActiveAddress(artUri), null),
    ]) {
      final left = budget - clock.elapsed;
      try {
        final path = await cache
            .getOrFetch(key, uri)
            .timeout(cap ?? (left < floor ? floor : left));
        if (path != null) return File(path);
      } on Object {
        // Fall through to the next size.
      }
    }
    return null;
  }

  /// A cover URI minted on the server's other address, re-signed onto the
  /// active one; any other URI is returned as is.
  Uri _onActiveAddress(Uri artUri) =>
      _readApiClient()?.authenticateCoverArtUri(artUri) ?? artUri;

  /// The local file of [coverArtId]'s cover if it is already cached for the
  /// system media controls, without downloading.
  String? cachedSystemArtwork(String coverArtId) =>
      _artCache?.cachedPath(coverArtId);

  /// The active deck plays on another device: every local-only path (second
  /// deck, EQ, ReplayGain, warm mute, ducking, offset and bridge seeks, local
  /// recovery and watchdogs) stays off it.
  bool get _remoteDeck => _player.isRemote;

  NavisPlayer _buildAudioPlayer({required bool enableEqualizer}) {
    _equalizerPipelineEnabled = enableEqualizer;
    final prebuilt = _prebuiltDeck;
    if (prebuilt != null) {
      _prebuiltDeck = null;
      return prebuilt;
    }
    return _outputFactory?.call() ??
        _playerFactory?.call() ??
        _buildBaseAudioPlayer();
  }

  /// Moves playback to the deck [remote] builds, or back to this device when
  /// it is null, at the current song and [position] (default: where the old
  /// deck is). [play] defaults to what was requested. The old remote deck only
  /// detaches; the cast controller alone stops its renderer.
  ///
  /// Runs in the queue lane behind any load in flight. A replace that cancels
  /// the waiting switch does not drop it: it is queued again behind the
  /// replace and moves that queue.
  @override
  Future<void> switchOutput(
    NavisPlayer Function()? remote, {
    Duration? position,
    bool? play,
  }) async {
    var started = false;
    while (!started && !_disposeHandlerStarted) {
      await _queueLane.enqueue((token) async {
        started = true;
        await _switchOutput(remote, token, position: position, play: play);
      });
    }
  }

  // Ride out brief outages and leave a reserve for playback recovery.
  @visibleForTesting
  static const androidLoadConfiguration = AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 180),
      maxBufferDuration: Duration(seconds: 180),
      targetBufferBytes: 32 * 1024 * 1024,
    ),
  );

  String get _playbackUserAgent =>
      playerRequestPolicy(desktop: _isDesktopRuntime).userAgent;

  NavisPlayer _buildBaseAudioPlayer({AudioPipeline? audioPipeline}) =>
      buildBaseAudioPlayer(
        desktop: _isDesktopRuntime,
        audioPipeline: audioPipeline,
        equalizerConfiguration: _equalizerPipelineEnabled
            ? _equalizerMessage(_desiredEqualizer)
            : null,
      );

  /// The real player builder, static so tests can inspect what the
  /// [LocalNavisPlayer] receives.
  @visibleForTesting
  static LocalNavisPlayer buildBaseAudioPlayer({
    required bool desktop,
    AudioPipeline? audioPipeline,
    EqualizerConfigurationMessage? equalizerConfiguration,
  }) {
    // Desktop hands URLs straight to libmpv (no local proxy, so lavf's cache://
    // protocol gets the original HTTPS stream). Mobile must keep the request
    // header proxy: it makes every http(s) source (including directStream,
    // offset seeks and radio) reach ExoPlayer/AVPlayer only as 127.0.0.1, which
    // is why cleartext http server addresses work despite Android's
    // network_security_config (#847). See docs/architecture.md.
    final policy = playerRequestPolicy(desktop: desktop);
    return LocalNavisPlayer(
      handleInterruptions: false,
      audioLoadConfiguration: androidLoadConfiguration,
      audioPipeline: audioPipeline,
      equalizerConfiguration: equalizerConfiguration,
      userAgent: policy.userAgent,
      useProxyForRequestHeaders: policy.useProxyForRequestHeaders,
    );
  }

  Future<void> _initialize() async {
    AppLogger.info('Audio handler init: start.');
    // No song yet: not [_writeActiveVolume], which cuts an untagged one.
    if (!_remoteDeck) await _player.setVolume(_userVolume);
    AppLogger.info(
      'Audio handler init: user volume applied '
      '(${_userVolume.toStringAsFixed(2)}).',
    );
    if (_supportsAudioSessionRuntime) {
      final session = await AudioSession.instance;
      AppLogger.info('Audio handler init: audio session acquired.');
      await session.configure(const AudioSessionConfiguration.music());
      AppLogger.info('Audio handler init: audio session configured.');
      _wireAudioSession(session);
    } else {
      AppLogger.info(
        'Audio handler init: audio_session integration skipped on this platform.',
      );
    }
    try {
      // Keep startup readiness strict: runtime settings should be applied before
      // exposing the handler as fully ready.
      await applyRuntimeSettings();
      AppLogger.info('Audio handler init: runtime settings applied.');
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Runtime playback settings apply failed during startup: '
        '$error\n$stackTrace',
      );
    }
    unawaited(
      _scrobbleService.flushDue().catchError((Object error, StackTrace stack) {
        AppLogger.warning(
          'Scrobble flush failed during startup: $error\n$stack',
        );
      }),
    );

    _emitSnapshot();
    await _notifyAndroidAutoBrowseRefresh();
    AppLogger.info('Audio handler init: ready.');
  }

  Future<void> _maintainCacheBeforePlayback() async {
    try {
      // Finish stale partial-file cleanup before queue restoration or an
      // external media-session Play request can start lock-cache downloads.
      await _rollingCacheManager.pruneMissingFiles();
      await _rollingCacheManager.pruneMissingPermanentFiles();
      await _rollingCacheManager.cleanupOrphanedRollingFiles();
      // Maintenance runs before restoration; saved rows are already in play order.
      final saved = await _playQueueDao.getQueueItems();
      final state = await _playQueueDao.getQueueState();
      final keep = _rollingCacheKeepSongIds();
      if (saved.isNotEmpty) {
        final index = (state?.currentIndex ?? 0).clamp(0, saved.length - 1);
        keep.add(_canonicalSongId(saved[index].id));
        if (state?.repeatMode != schema.RepeatMode.one) {
          if (index + 1 < saved.length) {
            keep.add(_canonicalSongId(saved[index + 1].id));
          } else if (state?.repeatMode == schema.RepeatMode.all) {
            keep.add(_canonicalSongId(saved.first.id));
          }
        }
      }
      await _rollingCacheManager.enforceBudget(
        maxBytes: _readRollingCacheBudgetBytes(),
        keepSongIds: keep,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Cache maintenance failed during startup: $error\n$stackTrace',
      );
    }
  }

  /// Retries a startup restore that was deferred because no playback source
  /// was available (no session yet, or offline without a cached copy). The
  /// queue is restored paused, and only while the user has not started other
  /// playback.
  @override
  Future<void> retryDeferredQueueRestore() {
    return _deferredQueueRestoreRetry ??= _retryDeferredQueueRestoreOnce()
        .whenComplete(() => _deferredQueueRestoreRetry = null);
  }

  bool _continuingIntoDeferredTail = false;

  /// A seek out of `completed` to this player index in this transport intent.
  /// See [_seekPlayerToIndex].
  ({int index, int transport})? _endedSeekEcho;

  /// Moves up to [count] songs from the front of the deferred tail into the
  /// native player with a single append; songs that cannot be resolved are
  /// dropped. A song that is only unavailable for now (offline, or no
  /// session) stays deferred with every song after it, and when nothing can
  /// be released this throws [PlaybackSourceTemporarilyUnavailableException]
  /// so callers retry later. [token] is honoured only before the native
  /// call: an append that succeeded is always committed, so the Dart queue
  /// never diverges from the player. Returns, per released tail entry, its offset from the old end
  /// of the materialised queue, or null when it was dropped.
  Future<List<int?>> _releaseTail({
    required int count,
    OperationToken? token,
  }) async {
    if (_deferredTail.isEmpty || count <= 0) return const <int?>[];
    var take = math.min(count, _deferredTail.length);
    final entries = _deferredTail.sublist(0, take);
    // Structure only: songs refreshed in place outside the lane (art, liked
    // state, canonical ids) do not invalidate this page.
    final queueRevision = _queueItems.structureRevision;
    final tailRevision = _deferredTail.structureRevision;
    final rows = await _rowsForDeferredEntries(entries);
    token?.checkCancelled();
    final resolved = <_PreparedQueueItem?>[];
    var retryFrom = rows.length;
    for (
      var start = 0;
      start < rows.length && retryFrom == rows.length;
      start += _queueFillBatchSizeLimit
    ) {
      final end = math.min(start + _queueFillBatchSizeLimit, rows.length);
      resolved.addAll(
        await Future.wait([
          for (var i = start; i < end; i++)
            if (rows[i] case final row?)
              _prepareSingleItemForQueueFill(
                row,
                onRetryLater: () => retryFrom = math.min(retryFrom, i),
              )
            else
              Future<_PreparedQueueItem?>.value(),
        ]),
      );
      token?.checkCancelled();
    }
    take = math.min(take, retryFrom);
    if (take == 0) {
      throw const PlaybackSourceTemporarilyUnavailableException(
        'Deferred songs are not playable right now.',
      );
    }
    final prepared = <_PreparedQueueItem>[];
    final offsets = <int?>[];
    for (final item in resolved.take(take)) {
      offsets.add(item == null ? null : prepared.length);
      if (item != null) prepared.add(item);
    }
    _shareLockCacheSources(prepared);
    // The lane serialises queue work, but a restore outside it (Android Auto
    // resume) can replace the queue meanwhile; release nothing then.
    if (_queueItems.structureRevision != queueRevision ||
        _deferredTail.structureRevision != tailRevision) {
      throw OperationCancelledException();
    }
    if (prepared.isEmpty) {
      _deferredTail.removeRange(0, take);
    } else {
      final inactiveDeck = _crossfadePlayer;
      final deckInSync =
          inactiveDeck != null &&
          inactiveDeck.sequence.length == _queueItems.length;
      if (replayGainInPipeline) {
        _stampReplayGainFor(prepared, [
          for (final queued in _queueItems)
            queued.extras?['albumId'] as String?,
          for (final item in prepared)
            item.mediaItem.extras?['albumId'] as String?,
        ], at: _queueItems.length);
      }
      await _runTimedPlayerOperation(
        generation: _activeLoadGeneration,
        operation: 'release deferred queue',
        reloadQueueOnTimeout: true,
        action: () => _player.addAudioSources(
          prepared.map((item) => item.audioSource).toList(growable: false),
        ),
        songId: prepared.first.song.id,
        cancelAfterSuccess: false,
      );
      // The append is committed: register what the player holds before
      // anything can wait (the deck mirror), as a queue fill does.
      _observeLockCacheForPrepared(prepared);
      final at = _queueItems.length;
      // Move the page from the tail to the materialised queue in one step,
      // so no snapshot sees it in both.
      _queueItems.addAll(prepared.map((item) => item.mediaItem));
      _deferredTail.removeRange(0, take);
      if (deckInSync) {
        await _mirrorInsertOnDeck(
          inactiveDeck,
          prepared,
          at: at,
          operation: 'release deferred queue',
        );
      }
    }
    final dropped = take - prepared.length;
    _reportDroppedSongs(<String>[
      for (var i = 0; i < take; i++)
        if (offsets[i] == null) entries[i].id,
    ], QueueDropReason.release);
    _tailReleaseCount++;
    _tailReleasedSongCount += prepared.length;
    _tailDroppedSongCount += dropped;
    _tailReleaseFailures = 0;
    _tailReleaseRetryAt = null;
    if (_deferredTail.isEmpty) {
      await _syncNativeLoopMode();
    }
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _broadcastPlaybackState();
    _emitSnapshot();
    if (dropped > 0) {
      _scheduleQueueItemsPersistence(context: 'deferred queue drop');
    }
    return offsets;
  }

  ProcessingState? _eqObservedProcessingState;
  int? _eqObservedIndex;
  bool _eqRefreshInFlight = false;

  /// The last song of the queue has ended; [_visiblePlaying] reads paused
  /// until playback is started or moved again.
  bool get _queueFinished => _queueFinishedAt != null;
  set _queueFinished(bool value) =>
      _queueFinishedAt = value ? _queueFinishedAt ?? DateTime.now() : null;
  DateTime? _queueFinishedAt;
  ProcessingState? _finishObservedProcessingState;

  /// Every cancel starts at once and the fields clear before any await, so a
  /// cancel that never returns cannot hold the queue lane, nor clear the next
  /// player's subscriptions when it returns late.
  Future<void> _disposePlayerListeners() async {
    final cancels = <Future<void>>[
      for (final subscription in <StreamSubscription<Object?>?>[
        _playbackEventSubscription,
        _currentIndexSubscription,
        _positionDiscontinuitySubscription,
        _shuffleModeSubscription,
        _loopModeSubscription,
        _activePositionSubscription,
        _bufferedPositionSubscription,
        _crossfadePositionSub,
      ])
        if (subscription != null) subscription.cancel(),
    ];
    _playbackEventSubscription = null;
    _currentIndexSubscription = null;
    _positionDiscontinuitySubscription = null;
    _shuffleModeSubscription = null;
    _loopModeSubscription = null;
    _activePositionSubscription = null;
    _bufferedPositionSubscription = null;
    _crossfadePositionSub = null;
    await Future.wait(cancels)
        .timeout(_playerResetTimeout, onTimeout: () => const <void>[]);
  }

  // ── Cross-fade logic ────────────────────────────────────────────────────

  /// Called on every position tick to decide whether to begin cross-fading.
  void _checkCrossfadeTrigger(Duration position) {
    if (!_crossfadeEnabled ||
        _isCrossfading ||
        _radioStation != null ||
        !_player.playing ||
        // Do not hand a pending selection or seek to another player.
        _isLoading ||
        _pendingSeek != null ||
        _pendingLogicalQueueSongIds != null) {
      return;
    }

    final current = _resolveCurrentQueueMetadata();
    if (_crossfadeDisabledReason == 'cellular' &&
        _readRuntimeSettings().crossfadeAllowStreaming) {
      _crossfadeFailedFrom = null;
      _crossfadeDisabledReason = null;
    }
    final failed = _crossfadeFailedFrom;
    if (failed != null &&
        failed.index == current.currentIndex &&
        failed.songId == current.mediaItem?.id) {
      return;
    }
    final duration = _effectivePlaybackDuration(current.mediaItem);
    if (duration == Duration.zero) {
      return;
    }

    final fadeDuration = Duration(seconds: _crossfadeDurationSeconds);
    final remaining = duration - position;
    if (remaining > fadeDuration + _crossfadePrepareLeadTime) {
      return;
    }

    final nextIndex = _getNextEffectiveIndex();
    // With no next song, a shuffle pass restarts from its beginning: ask the
    // rule about a fresh start so the duration and repeat-one checks still gate.
    final allowed = crossfadePairAllowed(
      fade: fadeDuration,
      type: _crossfadeType,
      loopMode: _player.loopMode,
      currentDuration: duration,
      currentAlbumId:
          _queueItems
                  .elementAtOrNull(_player.currentIndex ?? 0)
                  ?.extras?['albumId']
              as String?,
      nextAlbumId: nextIndex == null
          ? null
          : _queueItems[nextIndex].extras?['albumId'] as String?,
      nextOffset: nextIndex == null
          ? Duration.zero
          : _positionOffsetOf(_queueItems[nextIndex]),
    );
    if (!allowed) return;

    final delayBeforeFade = remaining > fadeDuration
        ? remaining - fadeDuration
        : Duration.zero;

    if (nextIndex == null) {
      if (_shouldStartNextShufflePass &&
          !_shouldDeferTail(_logicalQueueIds.length) &&
          _crossfadeType == 'normal') {
        unawaited(
          _startNextShufflePass(
            crossfade: true,
            delayBeforeFade: delayBeforeFade,
          ),
        );
      }
      return;
    }

    unawaited(_startCrossfade(nextIndex, delayBeforeFade: delayBeforeFade));
  }

  Future<void> _setVolumeIfChanged(NavisPlayer player, double target) async {
    if (identical(player, _player) && _warmMuted) target = 0;
    if ((player.volume - target).abs() <= _volumeNoopEpsilon) {
      return;
    }
    await player.setVolume(target);
  }

  void _rebindRadioMetadataServiceToActivePlayer() {
    final metadataSource = _radioMetadataService.metadataSource;
    _radioMetadataService.dispose();
    _radioMetadataService = _newRadioMetadataService();
    if (_radioStation != null) {
      final azuraInfo = _tryExtractAzuracast(_radioStation!.streamUrl);
      _radioMetadataService.startListening(
        stationId: _radioStation!.stationId,
        initialMetadataSource: metadataSource,
        azuracastApiUrl: azuraInfo?.$1,
        stationShortName: azuraInfo?.$2,
      );
    }
  }

  /// Restores the listed queue paused, or the saved one when none is listed (or
  /// a station is on). With a lane [token], the restore yields to a queue
  /// command issued while reading, resolving, or loading it.
  Future<void> _restoreQueueFromDisk({
    OperationToken? token,
    int? ownershipGeneration,
    bool prepareSources = true,
  }) async {
    if (_standDownForDamage()) return;
    // The saved queue may still be the one that was just cleared.
    if (_clearedEmpty) {
      _queueRestoreOutcome = 'empty';
      return;
    }
    // Taken before the reads: a queue command issued during them is newer.
    final owner = ownershipGeneration ?? _activeLoadGeneration;
    // A tap, Next or Previous already waits behind it: that one loads the
    // queue at its own song.
    if (ownershipGeneration == null && _navigationInFlightRevision != null) {
      _queueRestoreOutcome = 'superseded';
      return;
    }
    final clears = _queueClears;
    // A listed queue holds edits whose save is waiting, running or has failed:
    // the disk is older.
    final listed = _hasQueue && _radioStation == null;
    PlayQueueTableData? queueState;
    var entries = const <({SongsTableData song, int? originalOrder})>[];
    List<SongsTableData> queuedSongs;
    final Set<String> gone;
    int startIndex;
    Duration restorePosition;
    if (listed) {
      final row = _listedIndex ?? 0;
      restorePosition = _listedPosition;
      final List<SongsTableData?> rows;
      try {
        rows = await _rowsForDeferredEntries(_logicalQueueEntries());
        // Songs that left the library leave the queue.
        queuedSongs = rows.nonNulls.toList();
        gone = await _goneSongIds(queuedSongs, repair: prepareSources);
      } on Object catch (error, stackTrace) {
        token?.checkCancelled();
        if (_standDownForDamage(error)) return;
        AppLogger.warning(
          'Listed queue could not be read; keeping it. $error\n$stackTrace',
        );
        _queueRestoreOutcome = 'failed';
        return;
      }
      startIndex = rows.take(row).nonNulls.length;
      if (rows.elementAtOrNull(row) == null) restorePosition = Duration.zero;
    } else {
      queueState = await _playQueueDao.getQueueState();
      entries = await _playQueueDao.getQueueEntries();
      queuedSongs = [for (final entry in entries) entry.song];
      gone = await _goneSongIds(queuedSongs, repair: prepareSources);
      startIndex = queueState?.currentIndex ?? 0;
      restorePosition = Duration(
        milliseconds: math.max(0, queueState?.positionMs ?? 0),
      );
    }
    // So is a queue that was already coming when this restore was asked for.
    if ((token?.isCancelled ?? false) ||
        clears != _queueClears ||
        !_isActiveLoadGeneration(owner) ||
        _incoming?.modes != null) {
      if (_queueRestoreOutcome != 'timeout') {
        _queueRestoreOutcome = 'superseded';
      }
      return;
    }
    if (queuedSongs.isEmpty) {
      _queueRestoreOutcome = 'empty';
      return;
    }
    startIndex = startIndex.clamp(0, queuedSongs.length - 1);
    if (!listed) {
      // Shuffled queues saved without ranks must be written again.
      _savedQueueIds =
          queueState?.shuffleMode == schema.ShuffleMode.all &&
              entries.any((entry) => entry.originalOrder == null)
          ? null
          : [for (final song in queuedSongs) song.id];
      _shuffleEnabled = queueState?.shuffleMode == schema.ShuffleMode.all;
      _originalOrder = null;
      if (_shuffleEnabled) {
        final ranks = <int?>[for (final entry in entries) entry.originalOrder];
        if (ranks.every((rank) => rank != null)) {
          // Saved in play order with each song's unshuffled position.
          _originalOrder = <String>[
            for (final i in unshuffledIndices(ranks.cast<int>()))
              queuedSongs[i].id,
          ];
        } else {
          // Saved before Navis owned shuffle: the list is the unshuffled
          // order and the player shuffled natively. Shuffle what is left.
          _originalOrder = queuedSongs
              .map((song) => song.id)
              .toList(growable: false);
          queuedSongs = shuffledAfter(queuedSongs, startIndex, _shuffleRandom);
        }
      }
      // Before any load: a repeat press during it stays.
      if (queueState != null &&
          (ownershipGeneration == null ||
              _isActiveLoadGeneration(ownershipGeneration))) {
        _desiredLoopMode = switch (queueState.repeatMode) {
          schema.RepeatMode.one => LoopMode.one,
          schema.RepeatMode.all => LoopMode.all,
          schema.RepeatMode.off => LoopMode.off,
        };
      }
    }
    // One song that can never play again must not cost the rest of the queue.
    // The next save writes the shorter list with its index ([_savedQueueIds] is
    // the longer one).
    if (gone.isNotEmpty) {
      AppLogger.warning(
        'Queue restore skips ${gone.length} songs that left the server.',
      );
      final saved = queuedSongs[startIndex].id;
      (queuedSongs, startIndex) = _withoutSongs(queuedSongs, gone, startIndex);
      if (queuedSongs[startIndex].id != saved) restorePosition = Duration.zero;
    }
    if (listed && queuedSongs.length != _listedQueueIds.length) {
      _scheduleQueueItemsPersistence(context: 'songs left the library');
    }
    _restoredListen = (
      songId: queuedSongs[startIndex].id,
      position: restorePosition,
    );

    if (!prepareSources) {
      token?.checkCancelled();
      if (ownershipGeneration != null &&
          !_isActiveLoadGeneration(ownershipGeneration)) {
        return;
      }
      _queueItems
        ..clear()
        ..addAll(queuedSongs.map(_mediaItemForSong));
      // A load that did not finish leaves its window behind.
      _deferredHead.clear();
      _deferredTail.clear();
      _unlandedRow = null;
      _restoredQueueIndex = startIndex;
      _restoredQueuePosition = restorePosition;
      _queueRestoreOutcome = 'restored';
      queuedSongs.forEach(_rememberRemoteRow);
      queue.add(List<MediaItem>.unmodifiable(_queueItems));
      _setCurrentMediaItem(_queueItems[startIndex]);
      _broadcastPlaybackState();
      _emitSnapshot();
      await _notifyAndroidAutoBrowseRefresh();
      return;
    }

    // Restored like a queue replacement: the current item first, so startup
    // and media-session Play are not blocked by resolving every song, then the
    // rest in the queue lane.
    final generation = ownershipGeneration ?? ++_loadGeneration;
    _activeLoadGeneration = generation;
    _pendingLogicalQueueSongIds = List<String>.unmodifiable(
      queuedSongs.map((song) => song.id),
    );
    final loadToken = token ?? OperationToken();
    var start = startIndex;
    _PreparedQueueItem? startItem;
    try {
      PlaybackSourceUnavailableException? unavailable;
      // Like any rebuilt queue: on to the next song that can play.
      final onward = [
        for (var step = 0; step < queuedSongs.length; step++)
          (startIndex + step) % queuedSongs.length,
      ];
      int? next = startIndex;
      while (next != null) {
        start = next;
        try {
          startItem = await _replaceQueuePhase1(
            songs: queuedSongs,
            startIndex: start,
            autoPlay: false,
            persist: false,
            generation: generation,
            token: loadToken,
            initialPosition: start == startIndex
                ? restorePosition
                : Duration.zero,
            restoring: true,
          );
          unavailable = null;
          break;
        } on PlaybackSourceUnavailableException catch (error) {
          unavailable ??= error;
          // Only Play moves on from a song that cannot play for now.
          if (error is PlaybackSourceTemporarilyUnavailableException &&
              !_requestedPlaying) {
            break;
          }
        }
        next = await _firstPlayable(
          queuedSongs,
          onward.skip(onward.indexOf(start) + 1),
          () => _checkQueueWorkCurrent(loadToken, generation),
        );
      }
      if (unavailable != null) throw unavailable;
    } on PlaybackSourceUnavailableException catch (error) {
      token?.checkCancelled();
      await _relistSavedQueue(
        token,
        generation,
        row: startIndex,
        position: restorePosition,
      );
      _queueRestoreOutcome = 'deferred_auth';
      _queueRestoreDeferredReason = error.message;
      AppLogger.warning(
        'Playback queue restore deferred until a playback source is '
        'available: ${error.message}',
      );
      return;
    } on OperationCancelledException {
      // A newer queue command owns the player, the pending logical queue and
      // the saved queue; leave all of them intact.
      if (_queueRestoreOutcome != 'timeout') {
        _queueRestoreOutcome = 'superseded';
      }
      AppLogger.debug('Queue restore superseded by a newer queue command.');
      return;
    } on TimeoutException {
      token?.checkCancelled();
      await _relistSavedQueue(
        token,
        generation,
        row: startIndex,
        position: restorePosition,
      );
      _queueRestoreOutcome = 'timeout';
      return;
    } on Object catch (error, stackTrace) {
      token?.checkCancelled();
      if (_standDownForDamage(error)) {
        // Phase 1 stopped half-way: settle the load like a failed one.
        _clearPendingLogicalQueue();
        _completeQueueLoad(generation, failed: true);
        return;
      }
      if (error is UnopenedFileException) {
        // Only this file is bad: the queue stays, and Play passes over it.
        // [start] may be past songs that cannot play: listed there, the
        // recovery finds the song whose file did not open. With nothing to
        // go on to, the saved song and place stay.
        final row =
            start < queuedSongs.length - 1 || _desiredLoopMode == LoopMode.all
            ? start
            : startIndex;
        await _relistSavedQueue(
          token,
          generation,
          row: row,
          position: row == startIndex ? restorePosition : Duration.zero,
        );
        // A newer load took over during the relist: its transport is not ours.
        if (!_isActiveLoadGeneration(generation)) return;
        if (!_requestedPlaying) return;
        // The next song is then a seek in the player, not a new queue.
        if (_sequenceMatchesQueue(_player)) _restoredQueueIndex = null;
        // Or that Play goes on, with recently played songs.
        _supersedeTransportIntent(preserveSeek: true);
        unawaited(
          _recoverCurrentSongFromRemotePlaybackFailure(
            reason: 'file did not open',
          ),
        );
        return;
      }
      AppLogger.warning(
        'Queue restore failed; keeping the saved queue. $error\n$stackTrace',
      );
      await _relistSavedQueue(
        token,
        generation,
        row: startIndex,
        position: restorePosition,
      );
      _queueRestoreOutcome = 'failed';
      return;
    }

    token?.checkCancelled();
    // A newer queue owns the player now: nothing more of this restore.
    if (!_isActiveLoadGeneration(generation)) {
      _queueRestoreOutcome = 'superseded';
      return;
    }
    _queueRestoreOutcome = 'restored';
    if (startItem == null) {
      _clearPendingLogicalQueue();
      return;
    }
    final loaded = startItem;
    unawaited(
      _queueLane.fill((token) async {
        try {
          _checkQueueWorkCurrent(token, generation);
          await _replaceQueuePhase2(
            songs: queuedSongs,
            startIndex: start,
            startItem: loaded,
            persist: false,
            token: token,
            generation: generation,
            deferTail: _shouldDeferTail(queuedSongs.length),
          );
          _completeQueueLoad(generation);
        } on OperationCancelledException {
          AppLogger.debug('Queue restore fill superseded by a newer command.');
        } on Object catch (error, stackTrace) {
          AppLogger.warning(
            'Queue restore fill failed; the current item stays playable. '
            '$error\n$stackTrace',
          );
          _completeQueueLoad(generation);
        }
      }),
    );
  }

  /// The ids of [songs] the server no longer has and no download can play.
  /// [repair] also opens the downloads and drops the ones whose file is gone,
  /// as playing them would; startup only lists, and must not judge files on a
  /// drive that is not mounted yet. Everything is kept when the lookup fails;
  /// database damage is still thrown.
  Future<Set<String>> _goneSongIds(
    List<SongsTableData> songs, {
    required bool repair,
  }) async {
    final hidden = {
      for (final song in songs)
        if (song.serverDeletedAt != null) song.id: song,
    };
    if (hidden.isEmpty) return const {};
    try {
      // Paths an iOS launch could not move look missing: those files are there.
      final judgeFiles =
          repair &&
          !await _playQueueDao.attachedDatabase.hasUnverifiedContainerPaths();
      final downloaded = await _rollingCacheManager
          .getPermanentlyCachedSongIds();
      final gone = <String>{};
      for (final MapEntry(key: id, value: song) in hidden.entries) {
        if (downloaded.contains(id)) {
          if (!judgeFiles) continue;
          try {
            await _sourceResolver.resolveForSong(song);
            continue;
          } on PlaybackSourceTemporarilyUnavailableException {
            continue; // Its folder may only be away.
          } on PlaybackSourceUnavailableException {
            // Its file is gone too.
          }
        }
        gone.add(id);
      }
      return gone;
    } on Object catch (error) {
      if (_standsDownFor('lost song check', error)) rethrow;
      AppLogger.warning('Could not check for songs the server lost: $error');
      return const {};
    }
  }

  /// Whether [error], caught by [what], is database damage. Not
  /// [_standDownForDamage]: that marks a restore deferred, and the song checks
  /// also run for Android Auto and new queues.
  bool _standsDownFor(String what, Object error) {
    final damage = _damage;
    return damage != null && databaseStandsDown(damage, what, error);
  }

  bool get _restoreLoadFailed =>
      _queueRestoreOutcome == 'timeout' ||
      _queueRestoreOutcome == 'failed' ||
      _queueRestoreOutcome == 'deferred_damage';

  /// Lists the saved queue unloaded again after its load failed, for the
  /// next Play, and ends that load.
  Future<void> _relistSavedQueue(
    OperationToken? token,
    int generation, {
    required int row,
    required Duration position,
  }) async {
    // A queue listed since this load began is newer: leave it.
    if (_isActiveLoadGeneration(generation)) {
      _clearPendingLogicalQueue();
      // The load moved on to another song: back to the saved place.
      if (_unlandedRow != null && _unlandedRow != row) {
        _unlandedRow = row;
        _restoredQueuePosition = position;
      }
    }
    try {
      await _restoreQueueFromDisk(
        token: token,
        ownershipGeneration: generation,
        prepareSources: false,
      );
    } finally {
      _completeQueueLoad(generation, failed: true);
    }
  }

  /// Phase 2 of two-phase queue replacement: resolve the remaining songs
  /// in batches and incrementally insert them into the player.
  ///
  /// Runs inside `_queueLane.run` entries so it serialises with other queue
  /// mutations.  Checks [token] between batches to bail out early when a
  /// newer command supersedes this one.
  /// [keepUnavailable] (every queue that was there before, not a new one)
  /// leaves songs that only cannot play for now queued: see [_fillQueueBatch].
  /// Returns the start song's place in [_queueItems].
  Future<int> _replaceQueuePhase2({
    required List<SongsTableData> songs,
    required int startIndex,
    required _PreparedQueueItem startItem,
    required bool persist,
    required OperationToken token,
    required int generation,
    bool deferTail = false,
    bool keepUnavailable = true,
  }) async {
    final clampedIndex = startIndex.clamp(0, songs.length - 1);

    // Collect songs that still need resolution (everything except startIndex).
    // A long queue started deep inside materialises only [behind] songs
    // before the start one; earlier songs wait in the deferred head.
    final allBeforeStart = songs.sublist(0, clampedIndex);
    final headSongs = deferTail && allBeforeStart.length > _queueWindow.behind
        ? allBeforeStart.sublist(0, allBeforeStart.length - _queueWindow.behind)
        : const <SongsTableData>[];
    final beforeStart = allBeforeStart.sublist(headSongs.length);
    final allAfterStart = clampedIndex + 1 < songs.length
        ? songs.sublist(clampedIndex + 1)
        : <SongsTableData>[];
    // A long queue hands only a window after the start song to the native
    // player; the rest waits in the deferred tail and is released in pages as
    // playback approaches it.
    final afterStart = deferTail && allAfterStart.length > _queueWindow.ahead
        ? allAfterStart.sublist(0, _queueWindow.ahead)
        : allAfterStart;

    // We need to rebuild the player's audio source list to include all songs
    // in the correct order.  First, resolve sources for the remaining songs.
    final fillWatch = Stopwatch()..start();
    final fillTimings = <String, Object?>{'requested': songs.length};
    _lastQueueFill = fillTimings;
    _transportTrace.record(
      'queueFill',
      () => <String, Object?>{
        'phase': 'phase2Start',
        'requested': songs.length,
        'startIndex': clampedIndex,
        'songId': startItem.song.id,
      },
    );
    _queueFillResolveMs = 0;
    _queueFillNativeMs = 0;
    _queueFillBatches = 0;
    // The song after the start one may already be in the native player (iOS).
    final preloadedNext = afterStart.isEmpty ? null : startItem.gaplessNext;
    final skippedSongIds = <String>[];

    AppLogger.debug(
      'Queue replacement phase 2 start: requested=${songs.length} '
      'startIndex=$clampedIndex song=${startItem.song.id}',
    );

    // Each native insert re-sends the complete shuffle order to the platform
    // and rebuilds the player's sequence, so per-song inserts are O(n²) for a
    // large queue. Resolve a batch, then insert it with a single call. The
    // first batch is small so the upcoming track is available for gapless
    // playback almost immediately.
    //
    // Every batch moves from the deferred lists to _queueItems as it lands, so
    // the lists hold the whole queue, and match the player, wherever the fill
    // stops. The metadata anchor keeps the display on the tapped song.
    //
    // Songs after the start are appended first so the next track is queued
    // before the (possibly long) prefix is inserted behind the current item.
    final alreadyAppended = preloadedNext == null ? 0 : 1;
    var appended = alreadyAppended;
    while (appended < afterStart.length) {
      final batchEnd = math.min(
        appended + _queueFillBatchSize(appended - alreadyAppended),
        afterStart.length,
      );
      final (applied: _, :ended) = await _fillQueueBatch(
        batch: afterStart.sublist(appended, batchEnd),
        before: false,
        keepUnavailable: keepUnavailable,
        skippedSongIds: skippedSongIds,
        generation: generation,
        token: token,
        operation: 'replace queue append after',
      );
      if (ended) break;
      appended = batchEnd;
    }

    // Nearest the start song first, so the player never holds a gap.
    var startRow = 0;
    var unresolvedBefore = beforeStart.length;
    while (unresolvedBefore > 0) {
      final batchStart = math.max(
        0,
        unresolvedBefore -
            _queueFillBatchSize(beforeStart.length - unresolvedBefore),
      );
      final (:applied, :ended) = await _fillQueueBatch(
        batch: beforeStart.sublist(batchStart, unresolvedBefore),
        before: true,
        keepUnavailable: keepUnavailable,
        skippedSongIds: skippedSongIds,
        generation: generation,
        token: token,
        operation: 'replace queue insert before',
      );
      startRow += applied;
      unresolvedBefore = batchStart;
      _setQueueReplacementMetadataAnchor(
        expectedIndex: _deferredHead.length + startRow,
        mediaItem: startItem.mediaItem,
      );
      if (ended) break;
    }

    fillTimings['applyMs'] = fillWatch.elapsedMilliseconds;
    fillTimings['resolveTotalMs'] = _queueFillResolveMs;
    fillTimings['nativeTotalMs'] = _queueFillNativeMs;
    fillTimings['nativeBatches'] = _queueFillBatches;
    _checkQueueWorkCurrent(token, generation);
    await _clearInactiveDeckForQueueChange(
      generation: generation,
      songId: startItem.song.id,
    );

    if (_queueItems.length <= 1) _clearQueueReplacementMetadataAnchor();

    fillTimings['deckClearMs'] = fillWatch.elapsedMilliseconds;
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    fillTimings['queuePublishMs'] = fillWatch.elapsedMilliseconds;
    _broadcastPlaybackState();
    _emitSnapshot();
    fillTimings['snapshotMs'] = fillWatch.elapsedMilliseconds;
    fillTimings['prepared'] = _queueItems.length;
    fillTimings['skipped'] = skippedSongIds.length;
    fillTimings['deferred'] = _deferredTail.length;
    _transportTrace.record(
      'queueFill',
      () => <String, Object?>{
        'phase': 'phase2Complete',
        'prepared': _queueItems.length,
        'skipped': skippedSongIds.length,
        'deferred': _deferredTail.length,
      },
    );
    await _syncNativeLoopMode();

    AppLogger.debug(
      'Queue replacement phase 2 complete: requested=${songs.length} '
      'prepared=${_queueItems.length} skipped=${skippedSongIds.length} '
      'skippedIds=${skippedSongIds.join(',')}',
    );

    if (persist && !_disposeHandlerStarted) {
      await _persistSafely(() {
        fillTimings['persistStartMs'] = fillWatch.elapsedMilliseconds;
        return _persistQueueState(includeQueueItems: true);
      }, context: 'queue replacement (phase 2)');
    }
    fillTimings['persistMs'] = fillWatch.elapsedMilliseconds;
    return startRow;
  }

  static const int _queueFillFirstBatchSize = 8;
  static const int _queueFillBatchSizeLimit = 64;

  static int _queueFillBatchSize(int alreadyProcessed) => alreadyProcessed == 0
      ? _queueFillFirstBatchSize
      : _queueFillBatchSizeLimit;

  @override
  Future<void> replaceQueue(
    List<String> songIds, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) {
    _resetFailoverAccounting();
    return _playUserSelection(
      songIds.isEmpty ? null : songIds[startIndex.clamp(0, songIds.length - 1)],
      () => _replaceQueueIds(
        songIds,
        startIndex: startIndex,
        autoPlay: autoPlay,
        expandMatchFlows: expandMatchFlows,
        originalOrder: originalOrder,
        inPlayOrder: false,
      ),
    );
  }

  @override
  Future<void> replaceQueueWithData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) {
    _resetFailoverAccounting();
    final tapped = songs.isEmpty
        ? null
        : songs[startIndex.clamp(0, songs.length - 1)];
    return _playUserSelection(
      tapped?.id,
      title: tapped?.title,
      () => _replaceQueueRows(
        songs,
        startIndex: startIndex,
        autoPlay: autoPlay,
        expandMatchFlows: expandMatchFlows,
        originalOrder: originalOrder,
        inPlayOrder: false,
      ),
    );
  }

  @override
  Future<void> addToQueue(
    List<String> songIds, {
    bool expandMatchFlows = true,
    void Function()? onQueueEditStart,
  }) {
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{'action': 'addToQueue', 'count': songIds.length},
    );
    final asked = _transportGeneration;
    final userIntent = _userPlaybackIntent;
    final rows = _askedRows;
    return _enqueueQueueEdit(
      leaves: rows == null ? null : [...rows, ...songIds],
      (token) async {
        onQueueEditStart?.call();
        songIds = (await _expandMatchFlowIds(
          songIds,
          startIndex: 0,
          expandMatchFlows: expandMatchFlows,
        )).songIds;
        if (songIds.isEmpty) {
          return;
        }

        // When the queue is empty, fall back to a full queue setup so the player
        // initialises properly with the first item.
        if (!_hasQueue) {
          await _replaceQueueFromIds(
            songIds,
            startIndex: 0,
            autoPlay: true,
            persist: true,
            expandMatchFlows: false,
            asked: asked,
          );
          return;
        }

        await _appendToQueue(
          songIds.map(_DeferredQueueEntry.new).toList(growable: false),
          token: token,
          context: 'add to queue',
          userIntent: userIntent,
        );
      },
    );
  }

  /// Resolves [rows] concurrently in chunks, keeping queue order. `offsets`
  /// gives each row's index in `prepared`, or null when it was dropped.
  Future<({List<_PreparedQueueItem> prepared, List<int?> offsets})>
  _prepareRowsConcurrently(
    List<SongsTableData?> rows, {
    OperationToken? token,
    void Function(int index)? onRetryLater,
    bool replacesQueue = false,
  }) async {
    final prepared = <_PreparedQueueItem>[];
    final offsets = <int?>[];
    for (
      var start = 0;
      start < rows.length;
      start += _queueFillBatchSizeLimit
    ) {
      final chunk = rows.sublist(
        start,
        math.min(start + _queueFillBatchSizeLimit, rows.length),
      );
      final resolved = await Future.wait([
        for (var i = 0; i < chunk.length; i++)
          if (chunk[i] case final row?)
            _prepareSingleItemForQueueFill(
              row,
              onRetryLater: onRetryLater == null
                  ? null
                  : () => onRetryLater(start + i),
            )
          else
            Future<_PreparedQueueItem?>.value(),
      ]);
      for (final item in resolved) {
        offsets.add(item == null ? null : prepared.length);
        if (item != null) prepared.add(item);
      }
      token?.checkCancelled();
    }
    _shareLockCacheSources(prepared, replacesQueue: replacesQueue);
    return (prepared: prepared, offsets: offsets);
  }

  @override
  Future<QueueBatchEditResult> mergeIntoUpcoming(
    List<SongsTableData> songs, {
    required int notBefore,
    math.Random? random,
  }) async {
    const result = QueueBatchEditResult();
    if (songs.isEmpty) return result;
    await _enqueueQueueEdit(leaves: null, (token) async {
      if (!_hasQueue) return;
      final entries = songs.map(_deferredEntryFor).toList(growable: false);
      if (_queueUnheld) {
        await _editUnheld('merge upcoming', (queued, row) {
          final from = math.min(math.max(notBefore, row + 3), queued.length);
          final merged = _interleaveRandomly(
            queued.sublist(from),
            entries,
            random ?? math.Random(),
          );
          queued.replaceRange(from, queued.length, merged);
          return row;
        });
        return;
      }
      // The current song and the next two stay in the player (gapless, and
      // a stable "up next"); everything after them is merged in Dart. Once
      // songs are deferred, the songs the player holds stay too, so a merge
      // (one per batch of an artist's releases) makes no native call and
      // never races a cross-fade deck; the new songs still spread over every
      // later position. Before that, songs the player holds past the next
      // two go back to the deferred tail with one native call, and refills
      // release them again.
      final current = _player.currentIndex ?? 0;
      var mergeFrom = math.max(notBefore - _deferredHead.length, current + 3);
      if (_deferredTail.isNotEmpty) {
        mergeFrom = math.max(mergeFrom, _queueItems.length);
      }
      if (mergeFrom < _queueItems.length) {
        await _deferMaterialisedFrom(mergeFrom);
      }
      final tailStart = math.max(0, mergeFrom - _queueItems.length);
      final region = _deferredTail.sublist(
        math.min(tailStart, _deferredTail.length),
      );
      final merged = _interleaveRandomly(
        region,
        entries,
        random ?? math.Random(),
      );
      _deferredTail
        ..removeRange(
          math.min(tailStart, _deferredTail.length),
          _deferredTail.length,
        )
        ..addAll(merged);
      await _syncNativeLoopMode();
      _afterQueueEdit(context: 'merge upcoming');
    });
    return result;
  }

  /// Uniform random interleave of [incoming] into [existing], keeping the
  /// relative order of [existing]; O(n + m).
  static List<T> _interleaveRandomly<T>(
    List<T> existing,
    List<T> incoming,
    math.Random random,
  ) {
    final shuffled = List<T>.of(incoming)..shuffle(random);
    final result = <T>[];
    var a = 0;
    var b = 0;
    while (a < existing.length || b < shuffled.length) {
      final remainingA = existing.length - a;
      final remainingB = shuffled.length - b;
      if (remainingB > 0 &&
          (remainingA == 0 ||
              random.nextInt(remainingA + remainingB) < remainingB)) {
        result.add(shuffled[b++]);
      } else {
        result.add(existing[a++]);
      }
    }
    return result;
  }

  @override
  Future<QueueBatchEditResult> insertQueueRuns(
    List<QueueInsertRun> runs,
  ) async {
    final skipped = <String>[];
    if (runs.every((run) => run.songs.isEmpty)) {
      return const QueueBatchEditResult();
    }
    final rows = _askedRows;
    final sorted = List<QueueInsertRun>.of(runs)
      ..sort((a, b) => b.index.compareTo(a.index));
    final leaves = rows == null ? null : [...rows];
    for (final run in sorted) {
      leaves?.insertAll(
        run.index.clamp(0, leaves.length),
        run.songs.map((song) => song.id),
      );
    }
    await _enqueueQueueEdit(leaves: leaves, (token) async {
      if (!_hasQueue) return;
      final ordered = [
        for (final run in sorted)
          QueueInsertRun(_gapOfAsked(rows, run.index), run.songs),
      ];
      if (_queueUnheld) {
        await _editUnheld('insert queue runs', (queued, row) {
          var start = row;
          for (final run in ordered) {
            final at = run.index.clamp(0, queued.length);
            queued.insertAll(at, run.songs.map(_deferredEntryFor));
            if (at <= start) start += run.songs.length;
          }
          return start;
        });
        return;
      }
      var changed = false;
      for (final run in ordered) {
        if (run.songs.isEmpty) continue;
        final head = _deferredHead.length;
        final total = head + _queueItems.length + _deferredTail.length;
        final logical = run.index.clamp(0, total);
        final entries = run.songs
            .map(_deferredEntryFor)
            .toList(growable: false);
        if (logical < head) {
          // Among played songs the player no longer holds.
          _deferredHead.insertAll(logical, entries);
          changed = true;
          continue;
        }
        final index = logical - head;
        if (index >= _queueItems.length &&
            (_deferredTail.isNotEmpty || entries.length > _queueWindow.page)) {
          _deferredTail.insertAll(index - _queueItems.length, entries);
          changed = true;
          continue;
        }
        final rows = await _rowsForDeferredEntries(entries);
        var later = false;
        final (:prepared, :offsets) = await _prepareRowsConcurrently(
          rows,
          token: token,
          onRetryLater: (_) => later = true,
        );
        // Songs that only cannot play now wait at either end of the player's.
        if (later) {
          prepared.forEach(_disposeUnattached);
          if (index == 0) {
            _deferredHead.addAll(entries);
          } else if (index >= _queueItems.length) {
            _deferredTail.insertAll(0, entries);
          } else {
            await _insertAroundCurrent(
              entries,
              row: logical,
              token: token,
              context: 'insert queue runs',
            );
          }
          changed = true;
          continue;
        }
        for (var i = 0; i < entries.length; i++) {
          if (offsets[i] == null) skipped.add(entries[i].id);
        }
        if (prepared.isEmpty) continue;
        final at = math.min(index, _queueItems.length);
        _anchorPlayingRow(
          (row) => at <= row ? row + prepared.length : row,
          steps: true,
        );
        final inserted = await _applyMaterialisedInsert(
          prepared,
          at: at,
          operation: 'insert queue run',
        );
        skipped.addAll(
          prepared
              .where((item) => !inserted.contains(item))
              .map((item) => item.song.id),
        );
        changed = changed || inserted.isNotEmpty;
      }
      if (changed) {
        await _syncNativeLoopMode();
        _afterQueueEdit(context: 'insert queue runs');
      }
    });
    return QueueBatchEditResult(skippedSongIds: skipped);
  }

  @override
  Future<void> playNext(List<String> songIds, {bool expandMatchFlows = true}) {
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{'action': 'playNext', 'count': songIds.length},
    );
    final asked = _transportGeneration;
    final userIntent = _userPlaybackIntent;
    return _enqueueQueueEdit(leaves: null, (token) async {
      final expanded = (await _expandMatchFlowIds(
        songIds,
        startIndex: 0,
        expandMatchFlows: expandMatchFlows,
      )).songIds;
      final incoming = expanded
          .map((id) => id.trim())
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      if (incoming.isEmpty) {
        return;
      }

      if (!_hasQueue) {
        await _replaceQueueFromIds(
          incoming,
          startIndex: 0,
          autoPlay: true,
          persist: true,
          expandMatchFlows: false,
          asked: asked,
        );
        return;
      }

      if (_queueUnheld) {
        final originalRanks = _originalRanksFor(_logicalQueueIds);
        await _editUnheld('play next', (queued, row) {
          queued.insertAll(row + 1, incoming.map(_DeferredQueueEntry.new));
          if (originalRanks != null) {
            _originalOrder = List<String>.of(_originalOrder!)
              ..insertAll(originalRanks[row] + 1, incoming);
          }
          return row;
        });
        return;
      }

      // Resolve the new songs and insert them right after the current item
      // with one native call; this does not interrupt playback.
      final entries = incoming
          .map(_DeferredQueueEntry.new)
          .toList(growable: false);
      final rows = await _rowsForDeferredEntries(entries);
      var later = false;
      final (:prepared, offsets: _) = await _prepareRowsConcurrently(
        rows,
        token: token,
        onRetryLater: (_) => later = true,
      );
      token.checkCancelled();
      if (later) {
        prepared.forEach(_disposeUnattached);
        final current = _logicalCurrentIndex;
        if (current == null) throw StateError('No song is current.');
        final before = _originalOrder;
        if (_originalRanksFor(_logicalQueueIds) case final ranks?) {
          _originalOrder = List<String>.of(_originalOrder!)
            ..insertAll(ranks[current] + 1, incoming);
        }
        try {
          await _insertAroundCurrent(
            entries,
            row: current + 1,
            token: token,
            context: 'play next',
          );
        } on StateError {
          _originalOrder = before;
          rethrow;
        }
        return;
      }
      if (prepared.isEmpty) return;

      final wasPlayingBeforeMutation = _player.playing;
      // Behind a row that is being started, not the one the queue ended on.
      final currentIndex = (_insertStartRow ?? _player.currentIndex ?? 0).clamp(
        0,
        _queueItems.length - 1,
      );
      final insertAt = (currentIndex + 1).clamp(0, _queueItems.length);
      final queueWasCompletedBeforeInsertion =
          _player.processingState == ProcessingState.completed;
      final originalRanks = _originalRanksFor(_logicalQueueIds);
      final originalOrder = _originalOrder;
      _insertStartsRow = wasPlayingBeforeMutation;
      final inserted = await _applyMaterialisedInsert(
        prepared,
        at: insertAt,
        operation: 'play next insert',
      );
      if (inserted.isEmpty) return;
      if (originalRanks != null && originalOrder != null) {
        // Record duplicates before occurrence matching can confuse new and
        // old.
        _originalOrder = List<String>.of(originalOrder)
          ..insertAll(
            originalRanks[_deferredHead.length + currentIndex] + 1,
            inserted.map((item) => item.song.id),
          );
      }

      _resumeInsertedItemIfCompleted(
        wasPlayingBeforeMutation: wasPlayingBeforeMutation,
        queueWasCompletedBeforeInsertion: queueWasCompletedBeforeInsertion,
        firstInsertedIndex: insertAt,
        userIntent: userIntent,
      );
      _afterQueueEdit(context: 'play next');
    });
  }

  @override
  Future<void> retainCurrentSongAsQueue(String songId) {
    final asked = _transportGeneration;
    // While this song's own one-song queue loads, wait behind the load:
    // superseding it would load the song a second time.
    final seed = <String>[songId.trim()];
    // A Play that has not begun to load a restored queue yet counts too.
    final busy = _isLoading || _prepareQueueForUserPlayInFlight != null;
    final loading =
        busy &&
        (listEquals(_logicalQueueIds, seed) ||
            // Still resolving: not listed yet. A tapped song that is only
            // being saved loads nothing.
            !_savingSelection &&
                listEquals([
                  ...?_pendingLogicalQueueSongs?.map((song) => song.id),
                ], seed));
    // It ends every other load, but runs as an edit: a tap or Next made while
    // that load unwinds must not drop it.
    if (!loading) _queueLane.cancelCurrent();
    final generation = _activeLoadGeneration;
    // Behind its own load this work cancels nothing.
    final interrupting = busy && !loading;
    // A Pause during that load is not undone by keeping the shown song.
    final autoPlay =
        !interrupting ||
        _latestExplicitTransportPlaying != false ||
        _currentMediaItem?.id != seed.single;
    return _queueLane.enqueue((token) async {
      await _ready;
      // The load failed and the old queue stayed, or came back:
      // nothing of it may be cut, and the mix that asked must not add to it.
      // Songs added behind the seed while it loaded are cut below.
      if (loading &&
          !listEquals(_logicalQueueIds, seed) &&
          !(_logicalQueueIds.firstOrNull == seed.single &&
              _selectionLanded(seed.single))) {
        throw StateError('The song to retain did not load.');
      }
      final normalizedSongId = songId.trim();
      if (normalizedSongId.isEmpty) {
        return;
      }

      if (!_hasQueue) {
        await _replaceQueueFromIds(
          <String>[normalizedSongId],
          startIndex: 0,
          autoPlay: true,
          persist: true,
          expandMatchFlows: false,
          asked: asked,
        );
        return;
      }

      token.checkCancelled();
      await _playbackLane.run(() async {
        _cancelCrossfade();
        var currentIndex = _resolveCurrentQueueMetadata().currentIndex;
        currentIndex ??= _player.currentIndex;
        if (currentIndex == null ||
            currentIndex < 0 ||
            currentIndex >= _queueItems.length ||
            _queueItems[currentIndex].id != normalizedSongId) {
          final fallbackIndex = _queueItems.indexWhere(
            (item) => item.id == normalizedSongId,
          );
          if (fallbackIndex < 0) {
            try {
              await _replaceQueueFromIds(
                <String>[normalizedSongId],
                startIndex: 0,
                autoPlay: autoPlay || _latestExplicitTransportPlaying == true,
                persist: true,
                expandMatchFlows: false,
                asked: asked,
              );
            } on Object {
              // This work cancelled any load in progress, so it ends that load.
              if (!token.isCancelled) {
                _completeQueueLoad(generation, failed: true);
              }
              rethrow;
            }
            return;
          }
          currentIndex = fallbackIndex;
        }

        // The mix starts a new queue from the current song: it takes its own
        // mode (in order, shuffle off), not the previous queue's.
        _setQueueModes(_newQueueModes(null));
        if (_queueItems.length == 1 &&
            currentIndex == 0 &&
            _deferredHead.isEmpty &&
            _deferredTail.isEmpty) {
          return;
        }

        // This work cancelled a restore's load. One that reached the player
        // all the same is cut there, or the player keeps every song. A failed
        // or empty one is unlanded, so the Play pressed for it loads the song.
        if (interrupting && _restoredQueueIndex != null) {
          final state = _player.processingState;
          if (state != ProcessingState.idle &&
              state != ProcessingState.loading &&
              _sequenceMatchesQueue(_player)) {
            _restoredQueueIndex = null;
          } else if (_requestedPlaying) {
            _unlandedRow = _logicalIndexOf(_restoredQueueIndex);
            _restoredQueueIndex = null;
          }
        }
        if (_queueUnheld) {
          // The player does not hold this queue: nothing native to cut.
          _clearQueueReplacementMetadataAnchor();
          final at = _deferredHead.length + currentIndex;
          await _editUnheld('retain current queue item', (queued, _) {
            final only = queued[at];
            queued
              ..clear()
              ..add(only);
            return 0;
          });
          // This work ended the load that would have landed the song.
          if (interrupting && _unlandedRow != null && _requestedPlaying) {
            await _reloadQueueAfterTimeout((
              index: 0,
              position: _restoredQueuePosition,
              playing: true,
            ), token: token);
            // It did not load: its Play ends with it.
            if (_unlandedRow != null && !token.isCancelled) {
              _latestExplicitTransportPlaying = false;
              if (_player.playing) await _player.pause();
            }
          }
          return;
        }

        final kept = _queueItems[currentIndex];
        // The reorder anchor stays: the cut reads the playing row through it.
        _queueReplacementMetadataAnchor = null;
        _clearPendingLogicalQueue();
        _setCurrentMediaItem(kept);
        _smartNeighbours.clear();
        _tailReleaseFailures = 0;
        _tailReleaseRetryAt = null;
        queue.add(<MediaItem>[kept]);
        await _cutPlayerTo(
          currentIndex,
          currentIndex + 1,
          head: const [],
          tail: const [],
          token: token,
          context: 'retain current',
        );
      });
      // The queue was not reloaded, so the new mode reaches the player here.
      await _syncNativeLoopMode();
      queue.add(List<MediaItem>.unmodifiable(_queueItems));
      await _saveQueueSongs('retain current queue item');
      // This work cancelled any load in progress, so it ends that load.
      if (_isLoading && !token.isCancelled) {
        _completeQueueLoad(generation);
      }
      _broadcastPlaybackState();
      _emitSnapshot();
    });
  }

  @override
  Future<void> playFromIndex(int index) {
    _userPlaybackIntent++;
    _carOverrides++;
    _resetFailoverAccounting();
    return _selectIndex(index);
  }

  /// Selects [index] without touching the automatic failover count, for
  /// natural advances.
  /// [passOver], [natural] and [wrap] as for [_applyNavigationDecision].
  Future<void> _selectIndex(
    int index, {
    int passOver = 0,
    bool natural = false,
    bool wrap = false,
  }) {
    final logicalIds = _logicalQueueIds;
    if (index < 0 || index >= logicalIds.length) return Future<void>.value();
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{'action': 'playFromIndex', 'index': index},
    );
    _invalidatePendingStartupSelection();
    return _applyNavigationDecision(
      _navigationIntent.select(index),
      logicalIds: logicalIds,
      shouldPlay: true,
      context: 'play from index',
      passOver: passOver,
      natural: natural,
      wrap: wrap,
    );
  }

  @override
  Future<void> removeAt(int index) {
    cancelSeekPreview();
    final rows = _askedRows;
    final leaves = rows == null || index < 0 || index >= rows.length
        ? rows
        : ([...rows]..removeAt(index));
    return _enqueueQueueEdit(leaves: leaves, (_) async {
      final row = _rowOfAsked(rows, index);
      if (row == null) return;
      index = row;
      final head = _deferredHead.length;
      if (_queueUnheld) {
        if (index < 0 ||
            index >= head + _queueItems.length + _deferredTail.length) {
          return;
        }
        await _editUnheld('remove at', (queued, row) {
          queued.removeAt(index);
          return index < row ? row - 1 : math.min(row, queued.length - 1);
        });
        return;
      }
      if (index >= 0 &&
          index < head &&
          head + _queueItems.length + _deferredTail.length > 1) {
        // A played song the player no longer holds.
        _deferredHead.removeAt(index);
        _afterQueueEdit(context: 'remove at');
        return;
      }
      await _removeAtLocked(index - head);
    });
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) {
    cancelSeekPreview();
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{
        'action': 'reorderQueue',
        'from': oldIndex,
        'to': newIndex,
      },
    );
    final rows = _askedRows;
    var leaves = rows;
    if (rows != null &&
        oldIndex >= 0 &&
        oldIndex < rows.length &&
        newIndex >= 0 &&
        newIndex <= rows.length) {
      leaves = [...rows]..removeAt(oldIndex);
      leaves.insert(
        math.min(oldIndex < newIndex ? newIndex - 1 : newIndex, leaves.length),
        rows[oldIndex],
      );
    }
    return _enqueueQueueEdit(leaves: leaves, (token) async {
      var asked = rows;
      while (true) {
        final moving = _rowOfAsked(asked, oldIndex);
        if (moving == null) return;
        oldIndex = moving;
        newIndex = _gapOfAsked(asked, newIndex);
        final head = _deferredHead.length;
        final total = head + _queueItems.length + _deferredTail.length;
        if (total == 0 ||
            oldIndex < 0 ||
            oldIndex >= total ||
            newIndex < 0 ||
            newIndex > total) {
          return;
        }
        final adjusted = oldIndex < newIndex
            ? newIndex - 1
            : newIndex.clamp(0, total - 1);
        if (oldIndex == adjusted) return;
        if (_queueUnheld) {
          await _editUnheld('reorder queue', (queued, row) {
            queued.insert(adjusted, queued.removeAt(oldIndex));
            return _rowAfterMove(row, oldIndex, adjusted)!;
          });
          return;
        }
        if (oldIndex < head && adjusted < head) {
          // Both ends among played songs the player no longer holds.
          _deferredHead.insert(adjusted, _deferredHead.removeAt(oldIndex));
          _afterQueueEdit(context: 'reorder queue');
          return;
        }
        asked = _listedQueueIds;
        final lowest = math.min(oldIndex, adjusted);
        try {
          if (lowest < head) {
            // Bring the played songs involved back into the player first.
            await _releaseHead(count: head - lowest, token: token);
          }
          final shift = _deferredHead.length;
          if (_listedQueueIds.length == total && lowest >= shift) {
            await _reorderLocked(oldIndex - shift, newIndex - shift);
            return;
          }
        } on PlaybackSourceTemporarilyUnavailableException {
          // As below.
        }
        // A song in between is gone and left the queue: the rows moved.
        if (_listedQueueIds.length != total) continue;
        // A song that cannot play now is in the way: it stays out of the
        // player, so what the player holds is cut around the current song
        // instead.
        final current = _logicalCurrentIndex;
        if (current == null) throw StateError('No song is current.');
        _cancelCrossfade();
        final order = _logicalQueueEntries();
        order.insert(adjusted, order.removeAt(oldIndex));
        final moved = await _rearrangeQueue(
          order,
          current: current,
          newCurrent: _rowAfterMove(current, oldIndex, adjusted)!,
          token: token,
        );
        if (!moved) throw StateError('The player did not take the move.');
        return;
      }
    });
  }

  /// What Clear does at once: nothing of the listed queue stays, in memory or
  /// on disk. The caller then stops the player.
  void _emptyListedQueue() {
    // Now, not in the lane: a newer command can cancel the work below, and the
    // cleared songs must not come back when that command fails.
    _queueClears++;
    _clearOwed = true;
    _replacedQueue = null;
    _queueItems.clear();
    _deferredHead.clear();
    _deferredTail.clear();
    _unlandedRow = null;
    _restoredQueueIndex = null;
    _restoredQueuePosition = Duration.zero;
    queue.add(const <MediaItem>[]);
    _setCurrentMediaItem(null);
    _broadcastPlaybackState();
    _emitSnapshot();
    // Not awaited: a locked database must not delay the stop.
    unawaited(_persistSafely(_persistQueueState, context: 'clear queue'));
  }

  @override
  Future<void> clearQueue() {
    _userPlaybackIntent++;
    _carOverrides++;
    _restoredQueueIndex = null;
    _restoredQueuePosition = Duration.zero;
    _unlandedRow = null;
    _invalidatePendingStartupSelection();
    _navigationIntent.reset();
    _pendingLogicalQueueSongs = null;
    _supersedeTransportIntent(shouldPlay: false);
    _cancelCrossfade();
    _cancelRemotePlaybackStallWatchdog();
    _radioMetadataService.stop();
    _radioStation = null;
    final generation = _supersedeQueueWork();
    _emptyListedQueue();
    return _queueLane.run((token) async {
      await _ready;
      _checkQueueWorkCurrent(token, generation);
      await _sidecarDownloader.cancel();
      _sidecarSongsById.clear();
      _sidecarStreamUris.clear();
      _rollingCacheActivities.clear();
      _cacheReceivedBytes.clear();
      _reportRollingCacheActivity?.call(const RollingCacheActivity.idle());
      try {
        await _clearQueueInternal(persist: true, generation: generation);
      } finally {
        // Also when a native call hung: the rest of the clear is still owed.
        _completeQueueLoad(generation);
      }
    });
  }

  @override
  Future<void> resetSession() => clearQueue();

  @override
  Future<void> addQueueItem(MediaItem mediaItem) {
    return addToQueue(<String>[mediaItem.id]);
  }

  @override
  Future<void> addQueueItems(List<MediaItem> mediaItems) {
    return addToQueue(mediaItems.map((item) => item.id).toList());
  }

  @override
  Future<void> removeQueueItem(MediaItem mediaItem) async {
    final index = _queueItems.indexWhere((item) => item.id == mediaItem.id);
    if (index < 0) return;
    await removeAt(index + _deferredHead.length);
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    if (index < 0 || index >= _queueItems.length) return;
    await removeAt(index + _deferredHead.length);
  }

  @override
  Future<void> insertQueueItem(int index, MediaItem mediaItem) async {
    if (index < 0 || index > _queueItems.length) return;
    if (!_hasQueue) {
      await addToQueue(<String>[mediaItem.id]);
      return;
    }
    final logicalIndex = index + _deferredHead.length;
    final songs = await _libraryDao.getSongsByIds(<String>[
      _canonicalSongId(mediaItem.id),
    ]);
    await insertQueueRuns(<QueueInsertRun>[
      QueueInsertRun(logicalIndex, songs),
    ]);
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _queueItems.length) return;
    await playFromIndex(index + _deferredHead.length);
  }

  @override
  Future<void> play() async {
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{'action': 'play'},
    );
    _queueFinished = false;
    // Play keeps a pending focus retry's budget and a held seek target.
    final focusDeniedSince = _focusDeniedGeneration == _transportGeneration
        ? _focusDeniedSince
        : null;
    final heldRecovery = _pendingRemoteRecovery;
    final transportGeneration = _supersedeTransportIntent(
      shouldPlay: true,
      preserveSeek: true,
    );
    _autoFailovers = 0;
    await _ready;
    if (!_isCurrentTransportIntent(transportGeneration)) return;
    await _startupQueueRestore;
    if (!_isCurrentTransportIntent(transportGeneration)) return;

    if (_audioInterrupted) {
      // The user overrides a focus holder that may never return focus.
      // Abandon the cached request so that Play asks for focus again.
      _audioInterrupted = false;
      _interruptedTransportGeneration = null;
      try {
        await _audioSession?.setActive(false);
      } on Object {
        // Play still requests focus; a stale request only delays it.
      }
      if (!_isCurrentTransportIntent(transportGeneration)) return;
    }

    if (_quietStopInProgress ||
        _prematureTranscodeDeparture?.sourceReady == false) {
      // Hold playback until shutdown or the departed source's reopen finishes.
      _broadcastPlaybackState();
      _emitSnapshot();
      _scheduleTransportPersistence(context: 'play during recovery');
      return;
    }

    // A failed stream cannot play: re-prepare it once where it stopped.
    if (_radioStation == null &&
        _restoredRow == null &&
        !_isLoading &&
        _remoteSourceFailed &&
        _rearmRemoteRecovery(
          position:
              heldRecovery?.songId ==
                  _resolveCurrentQueueMetadata().mediaItem?.id
              ? heldRecovery?.position
              : null,
          autoPlay: true,
        )) {
      return;
    }

    // A stopped load may still be unwinding in the lane: let it, so that this
    // Play sees what it left in the player.
    if (_radioStation == null &&
        _restoredRow == null &&
        !_isLoading &&
        !_loadedSourceFailed &&
        !_queueLane.isIdle &&
        (_unlandedRow != null ||
            _player.audioSources.isEmpty ||
            _player.processingState == ProcessingState.idle ||
            _player.processingState == ProcessingState.loading) &&
        _hasQueue) {
      await _queueLane.enqueue((_) async {});
      await Future<void>.delayed(Duration.zero);
      if (!_isCurrentTransportIntent(transportGeneration)) return;
    }

    // A failed or superseded load left the player empty: Play loads the listed
    // queue at its current row. A remote song was re-prepared above. A busy
    // lane may be about to fill the player (output switch, timeout reload).
    if (_radioStation == null &&
        _restoredRow == null &&
        !_isLoading &&
        // An unlanded queue has nothing coming for it: its load queues behind
        // whatever keeps the lane busy.
        (_unlandedRow != null ||
            _player.audioSources.isEmpty &&
                (_loadedSourceFailed || _queueLane.isIdle)) &&
        _hasQueue) {
      _userPlaybackIntent++;
      await _selectIndex(
        _logicalCurrentIndex ?? _deferredHead.length,
        passOver: 1,
        wrap: true,
      );
      return;
    }

    // A stuck-buffering station is left to the stall watchdog. While a newer
    // load is owed, the reconnect waits for it.
    if (_radioStation != null &&
        (_player.processingState == ProcessingState.idle ||
            _player.processingState == ProcessingState.completed)) {
      _pendingRadioRecovery = (
        generation: transportGeneration,
        station: _radioStation!,
        since: DateTime.now(),
      );
      await _recoverRadioAfterNetworkFailure();
      return;
    }

    // A selected source has not reached phase one yet. The current play
    // intent will start it there; an empty-queue fallback here could replace
    // the user's newer selection with an older persisted queue.
    if (_radioStation == null &&
        !_hasQueue &&
        _isLoading &&
        _loadingSongId != null) {
      return;
    }

    if (_radioStation == null && (!_hasQueue || _restoredRow != null)) {
      final prepared = await _prepareBestAvailableQueueForUserPlay(
        transportGeneration,
      );
      if (!_isCurrentTransportIntent(transportGeneration)) return;
      // The saved queue did not load: it stays listed for the next Play.
      if (prepared && _restoredRow != null && _restoreLoadFailed) {
        _supersedeTransportIntent(shouldPlay: false);
        _broadcastPlaybackState();
        _emitSnapshot();
        return;
      }
      if (!prepared || (_radioStation == null && !_hasQueue)) {
        AppLogger.info('Android Auto resume: play ignored; queue is empty.');
        _supersedeTransportIntent(shouldPlay: false);
        _broadcastAndroidAutoPlaybackError(
          'No music is available. Open Navis on your phone when safe.',
        );
        return;
      }
    }

    if (_player.processingState == ProcessingState.completed &&
        _radioStation == null &&
        _pendingLogicalQueueSongIds == null) {
      final current = _logicalCurrentIndex;
      final length = _logicalQueueIds.length;
      if (current != null && current + 1 < length) {
        _userPlaybackIntent++;
        // With nothing after it to play, the queue starts again from the top.
        await _selectIndex(current + 1, passOver: 1, wrap: true);
        return;
      }
      if (navisShouldRestartCompletedQueue(
        queueLength: length,
        currentIndex: current,
        hasPendingLogicalQueue: false,
      )) {
        _anomalies.event('restartCompleted');
        if (_shuffleEnabled && length > 1) {
          await _startNextShufflePass();
          return;
        }
        if (_deferredHead.isNotEmpty) {
          _userPlaybackIntent++;
          await _selectIndex(0, passOver: 1, wrap: true);
          return;
        }
        if (current == 0 &&
            _positionOffsetOf(_currentMediaItem) > Duration.zero) {
          // The only song plays as an offset stream: restart it from zero.
          await seek(Duration.zero);
          return;
        }
        if (!await _seekOutOfEndedQueue(0, transportGeneration)) return;
        if (!_isCurrentTransportIntent(transportGeneration)) return;
      }
    }

    // The song resumed by itself: Play still lands on its held seek target.
    if (heldRecovery case final held?
        when held.requested &&
            held.position != null &&
            held.songId == _resolveCurrentQueueMetadata().mediaItem?.id) {
      unawaited(seek(held.position!));
    }
    // Only this Play inherits the budget; returning earlier must not leave it
    // to a later automatic play.
    _focusDeniedSince = focusDeniedSince;
    // play() must NOT go through _runSerialized — _player.play() returns a
    // Future that blocks until playback finishes/pauses.  Serializing it would
    // deadlock all subsequent operations (pause, seek, skip, queue changes).
    unawaited(_playWithFocusRecovery());
    _scheduleTransportPersistence(context: 'play');
  }

  @override
  Future<void> pause() async {
    _userPlaybackIntent++;
    _carOverrides++;
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{'action': 'pause'},
    );
    final transportGeneration = _supersedeTransportIntent(
      shouldPlay: false,
      preserveSeek: true,
    );
    // A tapped song still being saved is dropped here, so its load ends here:
    // nothing else would end it (#1474). After the Pause, so ending it cannot
    // start anything.
    final abandoned = _activeStartupTrace;
    if (abandoned != null &&
        abandoned.awaitingHandler &&
        _loadingSongId == abandoned.songId) {
      _completeQueueLoad(_activeLoadGeneration);
    }
    _invalidatePendingStartupSelection();
    await _ready;
    if (!_isCurrentTransportIntent(transportGeneration)) return;
    _cancelCrossfade();
    await _player.pause();
    _syncBridgeDownloadPriority();
    _broadcastPlaybackState();
    _emitSnapshot();
    _scheduleTransportPersistence(context: 'pause');
  }

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        // A headset button or play/pause key toggles, also during focus loss.
        // A pending focus retry is a Play the user can cancel. Android never
        // resumes after a permanent loss, so there is nothing to cancel.
        if (_visiblePlaying ||
            _interruptedTransportGeneration == _transportGeneration &&
                (_audioInterrupted ||
                    defaultTargetPlatform != TargetPlatform.android) ||
            _focusDeniedGeneration == _transportGeneration) {
          await pause();
        } else {
          await play();
        }
        return;
      case MediaButton.next:
        await skipToNext();
        return;
      case MediaButton.previous:
        await skipToPrevious();
        return;
    }
  }

  @override
  Future<void> applyRuntimeSettings() async {
    cancelSeekPreview();
    final runtime = _readRuntimeSettings();
    final wasCrossfadeEnabled = _crossfadeEnabled;
    _crossfadeSetting = runtime.crossfadeEnabled;
    _gaplessEnabled = navisEffectiveGaplessEnabled(
      gaplessEnabled: runtime.gaplessEnabled,
      crossfadeEnabled: _crossfadeEnabled && runtime.crossfadeAllowStreaming,
    );
    _crossfadeDurationSeconds = runtime.crossfadeDurationSeconds;
    _crossfadeType = runtime.crossfadeType;
    if (_isRepeatOneCrossfade && _crossfadeType != 'normal') {
      _cancelCrossfade();
    }

    if (_remoteDeck) await _player.setCrossfade(_crossfadeSpec);
    if (!_crossfadeEnabled) {
      _cancelCrossfade();
      if (wasCrossfadeEnabled || _crossfadePlayer != null) {
        await _disposeInactiveCrossfadeDeck();
      }
    } else if (_crossfadePlayer == null) {
      final inactiveDeck = _newCrossfadePlayer();
      _crossfadePlayer = inactiveDeck;
    }

    var desired = PlaybackAdjustments(
      speed: runtime.playbackSpeed,
      lockPitchToSpeed:
          playbackAdjustmentCapabilities.pitchSupported &&
          runtime.lockPitchToSpeed,
      pitchSemitones: playbackAdjustmentCapabilities.pitchSupported
          ? runtime.playbackPitchSemitones
          : 0,
    );
    if (!playbackAdjustmentCapabilities.supports(desired) &&
        desired.lockPitchToSpeed) {
      desired = desired.copyWith(pitchSemitones: 0, lockPitchToSpeed: false);
    }
    await _setPlaybackAdjustments(desired);

    // Apply ReplayGain volume normalization for current track. Only a mode
    // change takes Smart decisions again: the pre-amp and untagged level do
    // not change the album/track choice, and the volume is recomputed from
    // the frozen choice anyway.
    if (_appliedReplayGainMode != runtime.replayGainMode) {
      _appliedReplayGainMode = runtime.replayGainMode;
      _smartNeighbours.clear();
    }
    // The only live push: a settings change may move the playing song too.
    _applyReplayGainVolume(live: true);

    if (equalizerCapabilities.supported) {
      await _setEqualizer(runtime.equalizer ?? _desiredEqualizer);
    }
  }

  @override
  Future<void> previewSeek(Duration position) => _previewSeek(position);

  @override
  void cancelSeekPreview() {
    final preview = _seekPreview;
    _seekPreview = null;
    _seekPreviewExpiry?.cancel();
    _seekPreviewExpiry = null;
    preview?.request?.cancel();
  }

  @override
  Future<void> seek(Duration position) {
    if (_radioStation != null) return Future<void>.value();
    // A tapped song still being saved has no source to seek, and its load
    // would drop the seek anyway.
    if (_savingSelection) return Future<void>.value();
    // A listed queue whose load failed has nothing to seek: no skip, no play.
    if (!_isLoading &&
        (_unlandedRow != null || _restoredRow != null && _restoreLoadFailed)) {
      cancelSeekPreview();
      return Future<void>.value();
    }
    final songId =
        _loadingSongId ?? _resolveCurrentQueueMetadata().mediaItem?.id;
    if (songId == null) return Future<void>.value();
    // Every accepted user seek explains the move, even one that only re-arms
    // a held recovery.
    _anomalies.expect('seek', {'targetMs': position.inMilliseconds});
    final pending = _pendingRemoteRecovery;
    // A failed stream cannot seek; recovery reloads it at the new target.
    if (pending != null &&
        pending.songId == songId &&
        _pendingSeek == null &&
        !_isLoading &&
        _rearmRemoteRecovery(
          position: navisSanitizeSeekPosition(position),
          autoPlay: pending.autoPlay,
        )) {
      _queueFinished = false;
      return Future<void>.value();
    }
    _queueFinished = false;
    final plan = _seekPlan(position, songId);
    if ((plan != _SeekPlan.offset && plan != _SeekPlan.bridge) ||
        !_previewMatchesRelease(position, bridge: plan == _SeekPlan.bridge)) {
      cancelSeekPreview();
    }
    // A failure held for the seek this one replaces goes on to this one.
    final held = _pendingSeek != null && pending?.songId == songId
        ? pending
        : null;
    final generation = _supersedeTransportIntent(preserveSeek: true);
    _cancelPendingSeek();
    final request = _PendingSeek(
      generation: ++_seekRevision,
      songId: songId,
      queueIndex: _navigationIntent.desiredIndex ?? _logicalCurrentIndex,
      position: navisSanitizeSeekPosition(position),
      // Diagnostics builds only: other builds install and retain no callback.
      onStage: _transportTrace.enabled
          ? (stage) => _transportTrace.record(
              'seekStage',
              () => <String, Object?>{
                'generation': _lastSeek?.generation,
                'stage': stage,
              },
            )
          : null,
    );
    _seekFailureBlocksRecovery = false;
    _pendingSeek = _lastSeek = request;
    if (held != null) {
      _pendingRemoteRecovery = (
        generation: generation,
        songId: songId,
        position: request.position,
        autoPlay: held.autoPlay,
        requested: true,
      );
    }
    _playerRangeStart = (songId: songId, position: request.position);
    _transportTrace.record(
      'seekRequest',
      () => <String, Object?>{
        'songId': songId,
        'generation': request.generation,
        'requestedPositionMs': request.position.inMilliseconds,
        'positionMs': _player.position.inMilliseconds,
        'bufferedMs': _player.bufferedPosition.inMilliseconds,
        'sourceKind': _currentSourceKind,
      },
    );
    _broadcastPlaybackState();
    _emitSnapshot();
    return _seekLane.run((token) async {
      final started = Stopwatch()..start();
      final beforePosition = _player.position;
      final beforeBuffered = _player.bufferedPosition;
      final beforeSourceKind = _currentSourceKind;
      try {
        await _ready;
        await _startupQueueRestore;
        await _prepareRestoredQueueForTransport();
        await _waitForSeekSource(request, token);
        _cancelCrossfade();
        await _seekWithRecovery(
          request.position,
          token: token,
          transportGeneration: generation,
          seekRequest: request,
        );
        _checkSeekCurrent(request, token);
        request.outcome = 'completed';
        request.stage = 'done';
        _scheduleTransportPersistence(context: 'seek');
      } on OperationCancelledException {
        request.outcome = 'superseded';
        request.stage = 'done';
        // A newer seek has set its own target; otherwise the target was never
        // opened.
        if (identical(_lastSeek, request)) _dropPlayerRangeStart();
      } on Object catch (error, stackTrace) {
        request.outcome = 'failed';
        request.stage = 'done';
        if (identical(_lastSeek, request)) _dropPlayerRangeStart();
        // A load that failed under this seek left its queue unheld: it stays
        // on its row, with nothing to fail over.
        if (identical(_pendingSeek, request) && _queueUnheld) {
          // The seek took over that load's transport generation, so ending
          // its "play" falls to the seek. A later Play or Pause wins.
          if (!_isLoading && _isCurrentTransportIntent(generation)) {
            _supersedeTransportIntent(shouldPlay: false, preserveSeek: true);
          }
        } else if (identical(_pendingSeek, request)) {
          // A song that still advances is alive: it keeps playing quietly.
          // Desktop, or any platform whose failed reload left the player
          // empty (#203), fails over: nothing is left to keep playing.
          final shouldFailOver =
              (_isDesktopRuntime || _player.audioSources.isEmpty) &&
              !_playbackAdvancing;
          _seekFailureBlocksRecovery = !shouldFailOver;
          _seekFailurePosition = _player.position;
          AppLogger.warning('Seek failed: ${error.runtimeType}\n$stackTrace');
          if (shouldFailOver) {
            // Recovery exhausted this source: use ordinary failover or stop
            // the final song quietly so Play can reload it.
            final failedIndex = _locateQueueTarget(
              request.songId,
              request.queueIndex ?? 0,
            );
            _pendingSeek = null;
            _syncBridgeDownloadPriority();
            await _skipPastFailedRemoteSong(
              failedIndex,
              autoPlay: _requestedPlaying,
            );
          }
        }
      } finally {
        if (request.outcome != 'completed') request.previewRequest?.cancel();
        request.previewRequest = null;
        if (_scrobbleReplaySkipped case final skipped?) {
          _scrobbleReplaySkipped = skipped + _player.position - beforePosition;
        }
        _anomalies.event('seekDone', {'outcome': request.outcome});
        _recordSeekDiagnosticsEvent(<String, Object?>{
          'at': DateTime.now().toUtc().toIso8601String(),
          'generation': request.generation,
          'path':
              request.path ??
              (request.recoveryAttempts == 0 ? 'direct' : 'recovery'),
          'requestedPositionMs': request.position.inMilliseconds,
          'previewAdopted': request.previewOffset != null,
          'beforePositionMs': beforePosition.inMilliseconds,
          'beforeBufferedMs': beforeBuffered.inMilliseconds,
          'beforeSourceKind': beforeSourceKind,
          'afterPositionMs': _player.position.inMilliseconds,
          'afterSourceKind': _currentSourceKind,
          'elapsedMs': started.elapsedMilliseconds,
          'outcome': request.outcome,
          'recoveryAttempts': request.recoveryAttempts,
          if (request.unsettled.isNotEmpty) 'unsettled': request.unsettled,
        });
        if (identical(_pendingSeek, request)) {
          cancelSeekPreview();
          _pendingSeek = null;
          // A failure that came during the seek: recover it, unless the song
          // plays again.
          if (_remoteSourceFailed) {
            _rearmHeldRemoteRecovery();
          } else {
            _pendingRemoteRecovery = null;
          }
          _broadcastPlaybackState();
          _emitSnapshot();
        }
        if (identical(_lastSeek, request) &&
            _prematureTranscodeDeparture?.item.id == request.songId) {
          _prematureTranscodeDeparture = null;
          _captureTranscodeEndOccurrence(indexEvent: true);
        }
        _syncBridgeDownloadPriority();
      }
    });
  }

  /// Reduces a media URI to a song reference that carries no credentials:
  /// the stream `id` parameter, or the file name for local sources.
  static String? _diagnosticMediaReference(String? uri) {
    if (uri == null) return null;
    final parsed = Uri.tryParse(uri);
    if (parsed == null) return null;
    if (parsed.scheme == 'http' || parsed.scheme == 'https') {
      return parsed.queryParameters['id'];
    }
    return parsed.pathSegments.isEmpty ? null : parsed.pathSegments.last;
  }

  /// Stable opaque artwork identity for comparisons without exposing URL parts.
  static String? _diagnosticArtworkHash(String? url) => url == null
      ? null
      : sha256.convert(utf8.encode(url)).toString().substring(0, 16);

  @override
  Map<String, Object?> collectPlaybackDiagnostics() {
    final snapshot = _snapshot;
    final inactiveDeck = _crossfadePlayer;
    final songId = snapshot.currentSongId;
    final cacheActivity = _rollingCacheActivities.values.lastOrNull;
    final partialCacheBytes = _partialCacheBytesForSong(songId);
    final cachedPlayable = songId == null
        ? null
        : _cachedPlayable(songId, snapshot.duration);
    final radio = _radioStation;
    final publishedArt =
        radio != null && mediaItem.value?.id == 'radio:${radio.stationId}'
        ? mediaItem.value?.artUri?.toString()
        : null;
    return <String, Object?>{
      'songId': songId,
      'radio': radio == null
          ? null
          : <String, Object?>{
              'stationId': radio.stationId,
              'stationName': radio.stationName,
              'streamHost': Uri.tryParse(radio.streamUrl)?.host,
              'metadataSource': _radioMetadataService.metadataSource.name,
              'nowPlayingTitle': radio.nowPlayingTitle,
              'nowPlayingArtist': radio.nowPlayingArtist,
              'nowPlayingArtHost': radio.nowPlayingArtUrl == null
                  ? null
                  : Uri.tryParse(radio.nowPlayingArtUrl!)?.host,
              'nowPlayingArtHash': _diagnosticArtworkHash(
                radio.nowPlayingArtUrl,
              ),
              'publishedArtHost': publishedArt == null
                  ? null
                  : Uri.tryParse(publishedArt)?.host,
              'publishedArtHash': _diagnosticArtworkHash(publishedArt),
            },
      'currentIndex': snapshot.currentIndex,
      'queueLength': snapshot.queueSongIds.length,
      'playerSequenceLength': _player.sequence.length,
      'materializedLength': _queueItems.length,
      'deferredLength': _deferredTail.length,
      'deferredHeadLength': _deferredHead.length,
      // False while a replacement is still filling the player, by design;
      // otherwise the player and the Dart queue must agree.
      'queueSettled': !_isLoading && _pendingLogicalQueueSongIds == null,
      'playerVolume': _player.volume,
      'playerMatchesQueue': _sequenceMatchesQueue(_player),
      'crossfade': <String, Object?>{
        'enabled': _crossfadeEnabled,
        'active': _isCrossfading,
        'disabledReason': !_crossfadeEnabled
            ? 'setting'
            : _crossfadeDisabledReason,
        'lastFailure': _crossfadeLastFailure,
        'outgoing': _isCrossfading
            ? <String, Object?>{
                'playing': _player.playing,
                'volume': _player.volume,
                'positionMs': _player.position.inMilliseconds,
              }
            : null,
        'incoming': _isCrossfading
            ? <String, Object?>{
                'playing': inactiveDeck?.playing,
                'volume': inactiveDeck?.volume,
                'positionMs': inactiveDeck?.position.inMilliseconds,
              }
            : null,
        'inactiveDeckSequenceLength': inactiveDeck?.sequence.length,
        'inactiveDeckMatchesQueue': inactiveDeck == null
            ? null
            : _sequenceMatchesQueue(inactiveDeck),
        'activeDeckSources': _deckSourceCounts(_player),
        'inactiveDeckSources': inactiveDeck == null
            ? null
            : _deckSourceCounts(inactiveDeck),
        'phases': Map<String, int>.of(_crossfadePhaseCounts),
      },
      'shuffleEnabled': _shuffleEnabled,
      'replayGain': currentReplayGainDecision?.toJson(),
      'replayGainBoost': _replayGainBoostStatus,
      'replayGainLoudness': _readRuntimeSettings().replayGainLoudness.name,
      'replayGainLimiter': replayGainLimiterSupported,
      'proxy': _proxyStatus(),
      // Native order as the player holds it, for parity checks against the
      // logical queue (limited so large queues stay cheap to report).
      'native': <String, Object?>{
        'index': _player.currentIndex,
        // Always false: Navis owns shuffle.
        'shuffleEnabled': _player.shuffleModeEnabled,
        'sequenceIds': <String?>[
          for (final source in _player.sequence.take(64))
            navisNativeSourceSongId(source),
        ],
        'effectiveIndices': _player.effectiveIndices.take(64).toList(),
        // What mpv itself is playing, reduced to the stream `id` parameter or
        // the cache file name so no credential-bearing URI is reported.
        'mediaKitTransport': JustAudioMediaKit.debugTransportStates(),
        'mediaKitCurrent': JustAudioMediaKit.debugCurrentMediaUris()
            ?.map(_diagnosticMediaReference)
            .toList(),
      },
      'queueFill': _lastQueueFill,
      'counters': <String, Object?>{
        'tailReleases': _tailReleaseCount,
        'tailReleasedSongs': _tailReleasedSongCount,
        'tailDroppedSongs': _tailDroppedSongCount,
        'snapshotBroadcasts': _snapshotBroadcastCount,
        'queueEmissions': _queueEmissionCount,
        'queueEmittedItems': _queueEmittedItemCount,
        'timedPlayerOperations': _timedPlayerOperationCount,
        'nativeMoves': _nativeMoveCount,
      },
      'slowPersistence': List<Map<String, Object?>>.of(_slowPersistence),
      'persistence': <String, Object?>{
        'operations': _persistOperationCount,
        'runMs': _persistRunMs,
        'byContext': Map<String, int>.of(_persistContextCounts),
      },
      'playing': snapshot.playing,
      'processingState': snapshot.processingState.name,
      'isLoading': snapshot.isLoading,
      'loadingSongId': snapshot.loadingSongId,
      'positionMs': snapshot.position.inMilliseconds,
      'bufferedPositionMs': snapshot.bufferedPosition.inMilliseconds,
      'durationMs': snapshot.duration.inMilliseconds,
      'shuffleMode': snapshot.shuffleMode.name,
      // What audio_service pushes to the platform media session (the OS does
      // not print its shuffle mode); null without the mobile service path.
      'systemShuffleMode':
          _systemProjection?.playbackState.valueOrNull?.shuffleMode.name,
      'repeatMode': snapshot.repeatMode.name,
      'sourceKind': _currentSourceKind,
      'positionOffsetMs': _positionOffsetOf(_currentMediaItem).inMilliseconds,
      'lockCachingBypassed':
          songId != null && _lockCachingBypassedSongIds.contains(songId),
      'lockCachingBypassedSongIds': _lockCachingBypassedSongIds.toList(
        growable: false,
      ),
      'cacheActivity': cacheActivity == null
          ? null
          : <String, Object?>{
              'status': cacheActivity.status.name,
              'songId': cacheActivity.songId,
              'progress': cacheActivity.progress,
            },
      'partialCacheBytes': partialCacheBytes,
      'sidecarCacheActiveSongId': _sidecarDownloader.activeSongId,
      'sidecar': <String, Object?>{
        'paused': _sidecarDownloader.isPaused,
        'bytesPerSecond': _sidecarDownloader.activeBytesPerSecond,
      },
      'fastSeekBridge': _currentMediaItem?.extras?['bridgeFormat'] == null
          ? null
          : <String, Object?>{
              'format': _currentMediaItem!.extras!['bridgeFormat'],
              'offsetMs': _positionOffsetOf(_currentMediaItem).inMilliseconds,
            },
      'playerPositionMs': _player.position.inMilliseconds,
      'playerBufferedPositionMs': _player.bufferedPosition.inMilliseconds,
      'drawnBufferedPositionMs': _bufferState.bufferedPosition.inMilliseconds,
      'drawnAheadStartMs': _bufferState.aheadStart?.inMilliseconds,
      'drawnAheadEndMs': _bufferState.aheadEnd?.inMilliseconds,
      'cachedPlayablePositionMs': cachedPlayable?.position?.inMilliseconds,
      'cachedPlayableSource': cachedPlayable?.source,
      'cachedExtentProbes': _cachedExtentProbeCount,
      'userVolume': _userVolume,
      'effectivePlayerVolume': _player.volume,
      'playbackSpeed': _appliedAdjustments.speed,
      'playbackPitchSemitones': _appliedAdjustments.pitchSemitones,
      'lockPitchToSpeed': _appliedAdjustments.lockPitchToSpeed,
      'playerSpeed': _player.speed,
      'playerPitchFactor': playbackAdjustmentCapabilities.pitchSupported
          ? _player.pitch
          : 1,
      'crossfadeSpeed': _crossfadePlayer?.speed,
      'crossfadePitchFactor': playbackAdjustmentCapabilities.pitchSupported
          ? _crossfadePlayer?.pitch
          : null,
      'seekPreview': _seekPreview == null
          ? null
          : <String, Object?>{
              'offsetMs': _seekPreview!.key.offset.inMilliseconds,
              'bridge': _seekPreview!.key.bridge,
              'opened': _seekPreview!.request != null,
            },
      'seekEvents': List<Map<String, Object?>>.from(_seekDiagnosticsEvents),
      'anomalies': _anomalies.recent,
      'transportTrace': _transportTrace.entries,
      // What the seek bar's secondary line is drawn from (the handler's
      // buffer state, i.e. the player's buffered position for this song).
      'seekBar': <String, Object?>{
        'songId': _bufferState.songId,
        'bufferedMs': _bufferState.bufferedPosition.inMilliseconds,
      },
      // How much of the current song a local cache or download holds.
      'cacheProgress': <String, Object?>{
        'receivedBytes': partialCacheBytes,
        'totalBytes': _sidecarDownloader.activeSongId == songId
            ? _sidecarDownloader.activeTotalBytes
            : null,
      },
      'positionStreamLastEmitAgoMs': _lastPositionEmitAt == null
          ? null
          : DateTime.now().difference(_lastPositionEmitAt!).inMilliseconds,
      'seek': <String, Object?>{
        'generation': _lastSeek?.generation,
        'requestedPositionMs': _lastSeek?.position.inMilliseconds,
        'pending': _pendingSeek != null,
        'stage': _lastSeek?.stage,
        'outcome': _lastSeek?.outcome,
        'recoveryAttempts': _lastSeek?.recoveryAttempts,
      },
      'navigation': <String, Object?>{
        'revision': _navigationIntent.revision,
        'desiredIndex': _navigationIntent.desiredIndex,
        'confirmedIndex': snapshot.currentIndex,
        'pending': _navigationIntent.isPending,
        'pendingAgeMs':
            _navigationIntent.isPending && _navigationIssuedAt != null
            ? DateTime.now().difference(_navigationIssuedAt!).inMilliseconds
            : null,
        'supersededCount': _navigationSupersededCount,
        'completedCount': _navigationCompletedCount,
        'timeoutCount': _navigationTimeoutCount,
        'pendingQueueMutations': _queueLane.pendingCount,
      },
      'queueLane': _queueLane.diagnostics,
      'recovery': <String, Object?>{
        'stage': _recoveryStage,
        'inProgress': _remotePlaybackRecoveryInProgress,
      },
      'queueRestoreOutcome': _queueRestoreOutcome,
      'queueRestoreDeferredReason': _queueRestoreDeferredReason,
      'queueRestoreRetries': _queueRestoreRetryCount,
      'startupAttempts': <Map<String, Object?>>[
        for (final trace in _startupTraces) trace.toDiagnostics(),
      ],
    };
  }

  void _recordSeekDiagnosticsEvent(Map<String, Object?> event) {
    _transportTrace.record('seekEvent', () => event);
    _seekDiagnosticsEvents.add(event);
    if (_seekDiagnosticsEvents.length > _maxSeekDiagnosticsEvents) {
      _seekDiagnosticsEvents.removeRange(
        0,
        _seekDiagnosticsEvents.length - _maxSeekDiagnosticsEvents,
      );
    }
  }

  @override
  Future<void> skipToNext() {
    _userPlaybackIntent++;
    return _navigateRelative(forward: true);
  }

  @override
  Future<void> skipToPrevious() {
    _userPlaybackIntent++;
    return _navigateRelative(forward: false);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    cancelSeekPreview();
    // Pressed while a queue with its own modes is coming, it is for that one.
    final forIncoming = _incoming?.modes != null;
    final listings = _incomingModeListings;
    await _ready;
    // An edit in the lane before that queue's job would find nothing listed.
    while (forIncoming && _incomingReads != null) {
      // Pressed for a queue another one replaced: dropped with it.
      if (!await _incomingReads!.future) return;
    }
    final enabled = shuffleMode == AudioServiceShuffleMode.all;
    _transportTrace.record(
      'userAction',
      () => <String, Object?>{'action': 'shuffle', 'enabled': enabled},
    );
    // Nothing moves when the mode is this one already.
    final leaves = _openQueueEdits == 0 && enabled == _shownShuffle
        ? _askedRows
        : null;
    await _enqueueQueueEdit(leaves: leaves, (token) async {
      // That queue never listed: the listed one keeps its own order.
      if (forIncoming && listings == _incomingModeListings) return;
      if (enabled == _shuffleEnabled) return;
      _cancelCrossfade();
      final entries = _logicalQueueEntries();
      final current = _queueUnheld ? _listedIndex : _logicalCurrentIndex;
      if (entries.isEmpty || current == null) {
        // Nothing to reorder yet; a new queue sets its own mode.
        _shuffleEnabled = enabled;
        _originalOrder = enabled
            ? entries.map((entry) => entry.id).toList(growable: false)
            : null;
        return;
      }
      final ids = entries.map((entry) => entry.id).toList(growable: false);
      final previousEnabled = _shuffleEnabled;
      final previousOriginalOrder = _originalOrder;
      bool rearranged;
      if (enabled) {
        // Keep the current source playing first; shuffle every other occurrence.
        _originalOrder = ids;
        _shuffleEnabled = true;
        rearranged = await _rearrangeQueue(
          shuffledFromStart(entries, current, _shuffleRandom),
          current: current,
          newCurrent: 0,
          token: token,
        );
      } else {
        // The whole queue returns to its unshuffled order, including songs
        // added while shuffled, around the current song.
        final ranks = reconcileOriginalRanks(ids, _originalOrder ?? ids);
        final order = unshuffledIndices(ranks);
        _shuffleEnabled = false;
        _originalOrder = null;
        rearranged = await _rearrangeQueue(
          <_DeferredQueueEntry>[for (final i in order) entries[i]],
          current: current,
          newCurrent: order.indexOf(current),
          token: token,
        );
      }
      if (!rearranged) {
        _shuffleEnabled = previousEnabled;
        _originalOrder = previousOriginalOrder;
      }
    });
    await _persistSafely(_persistQueueState, context: 'set shuffle mode');
    await _syncNativeLoopMode();
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    cancelSeekPreview();
    await _ready;
    final loopMode = switch (repeatMode) {
      AudioServiceRepeatMode.one => LoopMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => LoopMode.all,
      AudioServiceRepeatMode.none => LoopMode.off,
    };
    if (_isRepeatOneCrossfade && loopMode != LoopMode.one) {
      _cancelCrossfade();
    }
    _desiredLoopMode = loopMode;
    if (_incoming case _IncomingQueue(:final over, :final modes)) {
      _incoming = _IncomingQueue(
        over: over,
        modes: modes == null
            ? null
            : (
                shuffled: modes.shuffled,
                originalOrder: modes.originalOrder,
                repeat: loopMode,
              ),
        pressedRepeat: modes == null ? loopMode : null,
      );
    }
    await _syncNativeLoopMode();
    await _persistSafely(_persistQueueState, context: 'set repeat mode');
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  PlaybackAdjustments _appliedAdjustments = const PlaybackAdjustments();
  // A native player without a tap answered `pitch_unavailable`: no pitch for
  // the rest of the session, so no adjustment is rolled back forever.
  bool _pitchUnavailable = false;
  EqConfiguration _desiredEqualizer = EqConfiguration.flat();
  Future<void> _equalizerLane = Future<void>.value();
  final _equalizerController = BehaviorSubject<EqApplicationState>.seeded(
    EqApplicationState(
      desired: EqConfiguration.flat(),
      applied: EqConfiguration.flat(),
    ),
  );

  @override
  EqCapabilities get equalizerCapabilities {
    if (!_equalizerPipelineEnabled || !_player.capabilities.eq) {
      return EqCapabilities.unavailable;
    }
    return _injectedEqualizerCapabilities ??
        (navisEqualizerSupported(android: _isAndroidRuntime)
            ? EqCapabilities.available
            : EqCapabilities.unavailable);
  }

  @override
  EqApplicationState get equalizerState => _equalizerController.value;

  @override
  Stream<EqApplicationState> get equalizerStateStream =>
      _equalizerController.stream;

  @override
  Future<void> setEqualizer(EqConfiguration values) async {
    await _ready;
    await _setEqualizer(values);
  }

  @override
  Future<void> refreshEqualizerState() async {
    if (!equalizerCapabilities.supported) return;
    await _equalizerLane;
    _emitEqualizerState(await _player.getEqualizerState());
  }

  Future<void> _adjustmentLane = Future<void>.value();
  final _adjustmentController = BehaviorSubject<PlaybackAdjustments>.seeded(
    const PlaybackAdjustments(),
  );

  @override
  Stream<PlaybackAdjustments> get playbackAdjustmentsStream =>
      _adjustmentController.stream;

  @override
  PlaybackAdjustments get playbackAdjustments => _appliedAdjustments;

  @override
  PlaybackAdjustmentCapabilities get playbackAdjustmentCapabilities {
    if (_adjustmentCapabilities != null) return _adjustmentCapabilities;
    if (JustAudioMediaKit.isRegistered && JustAudioMediaKit.pitch) {
      return PlaybackAdjustmentCapabilities.mediaKit;
    }
    if (_isAndroidRuntime) return PlaybackAdjustmentCapabilities.android;
    // iOS pitch lives in the equalizer's tap, so it exists with the pipeline.
    if (_isIosRuntime && _equalizerPipelineEnabled && !_pitchUnavailable) {
      return PlaybackAdjustmentCapabilities.ios;
    }
    return const PlaybackAdjustmentCapabilities();
  }

  @override
  Future<void> setPlaybackAdjustments(PlaybackAdjustments values) async {
    cancelSeekPreview();
    await _ready;
    await _setPlaybackAdjustments(values);
  }

  @override
  Future<void> setSpeed(double speed) => setPlaybackSpeed(speed);

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    cancelSeekPreview();
    await _ready;
    await _setPlaybackAdjustments(_appliedAdjustments, speed: speed);
  }

  @override
  Future<void> setVolume(double volume) async {
    await _ready;
    _userVolume = volume.clamp(0.0, 1.0);
    if (_isCrossfading) {
      // The outgoing deck is playing the next song: keep it muted and the
      // incoming deck at full volume until the hand-over completes.
      final progress = _outgoingAdvancedMidFade
          ? 1.0
          : _crossfadeFadeStartedAt == null
          ? 0.0
          : (DateTime.now()
                        .difference(_crossfadeFadeStartedAt!)
                        .inMilliseconds /
                    (_crossfadeRampMs > 0
                        ? _crossfadeRampMs
                        : _crossfadeDurationSeconds * 1000))
                .clamp(0.0, 1.0);
      await _player.setVolume(
        _replayGainVolumeFor(_fadingDeckItem) * (1 - progress),
      );
      final deck = _crossfadePlayer;
      if (deck != null) {
        await deck.setVolume(
          _replayGainVolumeFor(
                _queueItems.elementAtOrNull(
                  _crossfadeTargetIndex ?? _queueItems.length,
                ),
              ) *
              progress,
        );
      }
    } else {
      await _writeActiveVolume();
    }
  }

  @override
  Future<void> stop() async {
    _userPlaybackIntent++;
    _carOverrides++;
    // A Stop keeps the queue that was coming.
    _replacedQueue = null;
    _invalidatePendingStartupSelection();
    final transportGeneration = _supersedeTransportIntent(shouldPlay: false);
    if (_isLoading) {
      _completeQueueLoad(_supersedeQueueWork());
    }
    await _ready;
    if (!_isCurrentTransportIntent(transportGeneration)) return;
    _cancelCrossfade();
    await _player.pause();
    _sidecarDownloader.resume();
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck != null) {
      await inactiveDeck.pause();
      await _setVolumeIfChanged(inactiveDeck, 0);
    }
    _broadcastPlaybackState();
    _emitSnapshot();
    _scheduleTransportPersistence(context: 'stop');
  }

  @visibleForTesting
  void debugWireAudioSession(AudioSession session) =>
      _wireAudioSession(session);

  /// The observer of structural state before asynchronous delivery.
  ///
  /// Tests compare it with the native players at the instant of publication.
  @visibleForTesting
  void Function(PlaybackSnapshot)? debugSnapshotObserver;

  /// Whether no queue work, including idle releases and trims, is running
  /// or waiting.
  @visibleForTesting
  bool get debugQueueLaneIdle => _queueLane.isIdle;

  @visibleForTesting
  int? get debugInterruptedTransportGeneration =>
      _interruptedTransportGeneration;

  /// The player whose output is heard.
  @visibleForTesting
  NavisPlayer get debugActivePlayer => _player;

  /// The current queue entry's source and the one after it in play order (null
  /// at the end of the queue unless loop-all wraps), for the cast proxy.
  // ponytail: reads only the player's window of the queue (diagnostics-only
  // ceiling); take the logical queue if a production caller needs entries
  // beyond the window.
  ({IndexedAudioSource current, IndexedAudioSource? next})? castQueueSources() {
    final sequence = _player.sequence;
    final index = _player.currentIndex;
    if (index == null || index < 0 || index >= sequence.length) return null;
    final order = _player.effectiveIndices;
    final at = order.indexOf(index);
    final nextAt = at < 0
        ? -1
        : at + 1 < order.length
        ? at + 1
        : _player.loopMode == LoopMode.all
        ? 0
        : -1;
    final nextIndex = nextAt < 0 ? null : order[nextAt];
    return (
      current: sequence[index],
      next:
          nextIndex == null ||
              nextIndex == index ||
              nextIndex >= sequence.length
          ? null
          : sequence[nextIndex],
    );
  }

  /// Songs whose finished sidecar file still waits to replace the stream.
  @visibleForTesting
  Set<String> get debugFileSwapPending => _fileSwapPending;

  /// Publishes queue entry [index] as the current media item, as a premature
  /// departure to the old song does.
  @visibleForTesting
  void debugRepublishQueueItem(int index) =>
      _setCurrentMediaItem(_queueItems[index]);

  @visibleForTesting
  int get debugTransportGeneration => _transportGeneration;

  /// `transportGeneration:songId` keys whose first-byte allowance is spent.
  @visibleForTesting
  Set<String> get debugFirstByteAllowanceUsed => _firstByteAllowanceUsed;

  /// The cross-fade deck, when cross-fade is on.
  @visibleForTesting
  NavisPlayer? get debugInactiveDeck => _crossfadePlayer;

  @visibleForTesting
  Future<void> debugRebuildPlayerWithoutEqualizer() =>
      _rebuildPlayerWithoutEqualizer();

  @visibleForTesting
  Future<void> debugRebuildPlayerWithoutFloatOutput() =>
      _rebuildPlayerWithoutFloatOutput();

  @visibleForTesting
  bool get debugFloatOutputEnabled => _floatOutputEnabled;

  @visibleForTesting
  set debugFloatOutputEnabled(bool value) => _floatOutputEnabled = value;

  /// Makes the Android-only DSP failure detection run on the test host.
  @visibleForTesting
  set debugAndroidRuntime(bool value) => _debugAndroidRuntime = value;

  @visibleForTesting
  void debugArmWarmMute(MediaItem? item) => _armWarmMute(item);

  @visibleForTesting
  bool get debugWarmMuteArmed => _warmMuteArmed;

  /// Counts every accepted seek, whether or not it reaches the deck.
  @visibleForTesting
  int get debugSeekRevision => _seekRevision;

  /// The desktop navigation's sidecar wait for [item], null when none.
  @visibleForTesting
  Object? debugSidecarWaitFor(MediaItem? item) => _sidecarWaitFor(item);

  @visibleForTesting
  bool get debugRemoteStallTimerArmed => _remotePlaybackStallTimer != null;

  /// The rows before the first one the player holds.
  @visibleForTesting
  int get debugDeferredHeadLength => _deferredHead.length;

  /// Gives queue entry [index] a transcode offset, as an offset seek would.
  @visibleForTesting
  void debugSetQueueItemOffset(int index, Duration offset) {
    final item = _queueItems[index];
    _queueItems[index] = item.copyWith(
      extras: {...?item.extras, 'positionOffsetMs': offset.inMilliseconds},
    );
  }

  /// Sends [deck] its ReplayGain levels as the handler does.
  @visibleForTesting
  Future<void> debugSendReplayGainBoostTo(NavisPlayer deck) =>
      _sendReplayGainLevelsTo(deck);

  /// The songs whose Smart ReplayGain neighbours are frozen.
  @visibleForTesting
  Set<String> get debugSmartFrozenSongIds => _smartNeighbours.keys.toSet();

  /// Prepares the cross-fade deck for the next song and starts it, as the
  /// position trigger would; [debugCompleteCrossfade] then hands over.
  @visibleForTesting
  Future<void> debugStartCrossfade() async {
    final next = _getNextEffectiveIndex();
    if (next == null &&
        _shouldStartNextShufflePass &&
        !_shouldDeferTail(_logicalQueueIds.length)) {
      await _startNextShufflePass(crossfade: true);
      return;
    }
    if (next == null) throw StateError('Nothing follows the current song.');
    await _startCrossfade(next, delayBeforeFade: Duration.zero);
  }

  /// Ends a started cross-fade now, as the end of the fade would.
  @visibleForTesting
  Future<void> debugCompleteCrossfade() => _completeCrossfade();

  /// Offers a cross-fade as a position tick at [position] would.
  @visibleForTesting
  void debugCheckCrossfadeTrigger(Duration position) =>
      _checkCrossfadeTrigger(position);

  /// Test hook: whether the full download of [songId] waits for its prefetch.
  @visibleForTesting
  bool debugRemoteFullDownloadHeld(String songId) =>
      _remoteFullDownloadHeld(songId);

  /// Test hook: the song whose Android lock-cache next-song warm runs.
  @visibleForTesting
  String? get debugLockCacheWarmSongId => _lockCacheWarm?.songId;

  /// Test hook: number of songs inside their post-answer settle delay.
  @visibleForTesting
  int get debugRemoteSettlingCount => _remoteSettling.length;

  /// Queue edits enqueued so far.
  @visibleForTesting
  int get debugQueueEditCount => _queueEditSequence;

  /// Play time counted towards the current failover chain.
  @visibleForTesting
  Duration get debugPlayedSinceFailover => _playedSinceFailover;

  /// Recovers the current remote song as the stall watchdog would.
  @visibleForTesting
  Future<void> debugRecoverCurrentSong() =>
      _recoverCurrentSongFromRemotePlaybackFailure(
        reason: 'remote playback stalled',
      );

  /// Recovers the players as a timed-out native call would.
  @visibleForTesting
  Future<void> debugRecoverPlayersFromTimeout() => _recoverPlayersFromTimeout(
    generation: _loadGeneration,
    operation: 'test',
  );

  /// Writes coalesced queue and transport saves and waits for persistence.
  @visibleForTesting
  Future<void> debugFlushQueuePersistence() async {
    await _flushQueueItemsPersistence();
    if (_transportPersistTimer != null) {
      _transportPersistTimer?.cancel();
      _transportPersistTimer = null;
      await _persistSafely(
        _persistPosition,
        context: 'flush transport persistence',
      );
    }
    await _persistTail;
  }

  /// Saves the queue, row and position now, for an app that is about to quit
  /// or hide; playback goes on. Never throws, and gives up waiting after two
  /// seconds: while a save is stuck, later calls do not wait for it again.
  Future<void> savePlaybackNow() {
    // A phone has no such moment; its saves stay as they are.
    if (!_isDesktopRuntime) return Future<void>.value();
    // Closing makes its own save.
    if (_disposeHandlerStarted) return _boundedSave(disposeHandler());
    // A running save may have read the place already.
    _playbackSaveAgain = true;
    final running = _playbackSaveNow;
    if (running != null) return running;
    final save = () async {
      while (_playbackSaveAgain) {
        _playbackSaveAgain = false;
        await _flushQueueItemsPersistence();
        await _persistSafely(_persistPosition, context: 'app closing');
      }
    }();
    final bounded = _playbackSaveNow = _boundedSave(save);
    unawaited(
      save
          .whenComplete(() => _playbackSaveNow = null)
          .catchError((Object _) {}),
    );
    return bounded;
  }

  Future<void>? _playbackSaveNow;
  bool _playbackSaveAgain = false;

  static Future<void> _boundedSave(Future<void> save) async {
    try {
      await save.timeout(const Duration(seconds: 2));
    } on Object catch (error) {
      AppLogger.warning('Saving playback before closing failed: $error');
    }
  }

  /// At most one refresh waits at a time (the Android worker hook can fire
  /// every second): a call made while one is queued shares it, and one made
  /// after it started queues another, so newer rows are never missed.
  Future<void>? _queuedReplayGainRefresh;

  @override
  Future<void> refreshQueuedSongReplayGain() {
    final waiting = _queuedReplayGainRefresh;
    if (waiting != null) return waiting;
    final job = _enqueueQueueEdit(leaves: null, upkeep: true, (_) {
      _queuedReplayGainRefresh = null;
      return _refreshQueuedSongReplayGain();
    });
    _queuedReplayGainRefresh = job;
    // A job cancelled before it started never clears the flag itself.
    unawaited(
      job.catchError((Object _) {}).whenComplete(() {
        if (identical(_queuedReplayGainRefresh, job)) {
          _queuedReplayGainRefresh = null;
        }
      }),
    );
    return job;
  }

  @override
  Future<void> applySongIdentityAliases(Map<String, String> aliases) {
    final normalized = <String, String>{
      for (final entry in aliases.entries)
        if (entry.key.trim().isNotEmpty &&
            entry.value.trim().isNotEmpty &&
            entry.key != entry.value)
          entry.key: entry.value,
    };
    if (normalized.isEmpty) {
      return Future<void>.value();
    }
    // The aliases apply at once; the queue catches up as a queue edit nobody
    // waits for. Sync calls this from inside a database transaction (before
    // it remaps the rows, which also rewrites the saved queue), so waiting
    // for queue work there deadlocked: the edit queued behind work that read
    // the database, or saved the queue itself, while the transaction held it.
    // The newest rename of an id wins: an id renamed to is current again, so
    // its own older rename goes (A to B, later B to A). Not one this batch
    // renames on: a chain read back from the store comes in any row order.
    for (final target in normalized.values) {
      if (!normalized.containsKey(target)) _songIdentityAliases.remove(target);
    }
    // All in before any is followed: one at a time would walk into an older
    // entry that a later one of the batch replaces.
    _songIdentityAliases.addAll(normalized);
    for (final key in _songIdentityAliases.keys.toList(growable: false)) {
      _songIdentityAliases[key] = _canonicalSongId(_songIdentityAliases[key]!);
    }
    // With no queue now, a discarded remap has nothing to come back to.
    _remapQueueWhenFree(keep: _hasQueue);
    return Future<void>.value();
  }

  void _remapQueueWhenFree({required bool keep}) {
    unawaited(
      _enqueueQueueEdit(leaves: null, upkeep: true, (_) async {
        _remapQueueToCanonicalIds();
      }).catchError((Object error) {
        // A newer command discards waiting edits, and the queue may outlive
        // it: a failed replacement, Stop, a tapped song that is not saved.
        if (keep &&
            error is OperationCancelledException &&
            !_disposeHandlerStarted) {
          _remapQueueWhenFree(keep: keep);
          return;
        }
        AppLogger.debug('Song identity queue remap skipped: $error');
      }),
    );
  }

  @override
  Future<void> onTaskRemoved() async {
    await _persistSafely(_persistPosition, context: 'task removed');
    await super.onTaskRemoved();
  }

  @override
  Future<void> onNotificationDeleted() {
    return pause();
  }

  Map<String, Object?> _proxyStatus() {
    // Only the on-device player owns a loopback proxy.
    final player = _player;
    final state = switch (player) {
      // ignore: invalid_use_of_visible_for_testing_member, reason: read-only #527 status.
      LocalNavisPlayer() => player.debugProxyState,
      _ => (running: false, port: null),
    };
    return {'running': state.running, 'port': state.port};
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) {
    if (diagnosticsBuildEnabled &&
        const bool.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS') &&
        const String.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS_MODE') ==
            'clone' &&
        const String.fromEnvironment('NAVIS_APP_ID_SUFFIX') != '') {
      if (name == 'navisDiagnosticsDenyFocus') {
        final player = _player;
        if (player case LocalNavisPlayer()) {
          // ignore: invalid_use_of_visible_for_testing_member, reason: bounded fault in an authenticated profile clone only.
          player.debugAudioFocusDenialsRemaining = 3;
        }
        return Future<void>.value();
      }
      if (name == 'navisDiagnosticsCloseProxy' ||
          name == 'navisDiagnosticsCloseProxyNotified') {
        // Harness only (#527): force-close the loopback proxy socket, silently
        // or with `running` cleared so the rebind path can run.
        final player = _player;
        if (player case LocalNavisPlayer()) {
          // ignore: invalid_use_of_visible_for_testing_member, reason: bounded fault in an authenticated profile clone only.
          return player.debugKillProxy(
            notified: name == 'navisDiagnosticsCloseProxyNotified',
          );
        }
        return Future<void>.value();
      }
      if (name == 'navisDiagnosticsRawSeekBack') {
        // Harness only: a raw player seek that bypasses seek(), so the
        // position goes back about 6 s with nothing explaining it.
        final target = _player.position - const Duration(seconds: 6);
        return _player.seek(target.isNegative ? Duration.zero : target);
      }
      if (name == 'navisDiagnosticsRecreateService') {
        return const MethodChannel('com.navis.app/playback_recovery')
            .invokeMethod<void>('recreateService');
      }
    }
    if (name == 'navisServiceRecreated') {
      AppLogger.startup(
        StartupEvent.mediaServiceRecovery,
        outcome: StartupOutcome.success,
      );
      return Future<void>.value();
    }
    if (name == 'clearQueue') {
      return clearQueue();
    }
    // Stale car/notification taps while radio plays are ignored.
    if ((name == navisToggleShuffleAction || name == navisCycleRepeatAction) &&
        _radioStation != null) {
      return Future<void>.value();
    }
    if (name == navisCycleRepeatAction) {
      return setRepeatMode(nextRepeatMode(_mapRepeatMode(_shownRepeat)));
    }
    if (name == navisToggleShuffleAction) {
      final targetMode = _shownShuffle
          ? AudioServiceShuffleMode.none
          : AudioServiceShuffleMode.all;
      return setShuffleMode(targetMode);
    }
    if (name == navisToggleLikeAction) {
      return toggleLike();
    }
    return super.customAction(name, extras);
  }

  Future<void> Function(String) _preferredMixCallback;
  Future<void> Function(String) _preferredMixToggleCallback;

  @override
  void registerPreferredMixCallback(
    Future<void> Function(String seedSongId) callback,
  ) {
    _preferredMixCallback = callback;
  }

  @override
  void registerPreferredMixToggleCallback(
    Future<void> Function(String seedSongId) callback,
  ) {
    _preferredMixToggleCallback = callback;
  }

  @override
  Future<void> toggleLike() => _toggleCurrentSongLike();

  @override
  Future<void> syncSongLikedState(String songId, {required bool liked}) =>
      _syncSongLikedState(songId, liked: liked);

  Future<void> disposeHandler() => _disposeHandlerFuture ??= _disposeHandler();

  Future<void> _disposeHandler() async {
    _disposeHandlerStarted = true;
    if (JustAudioMediaKit.standInForFile == _standInForFile) {
      JustAudioMediaKit.standInForFile = null;
    }
    _loadStartSource = null;
    cancelSeekPreview();
    _cancelLockCacheWarm();
    _resumeLockCacheDownloads();
    _clearFollowerRetention();
    // A 100% progress event during the awaits below must not feed the chain
    // or register a track after disposal began.
    final progressStops = [
      for (final subscription in _cacheProgressSubscriptions.values)
        subscription.cancel(),
    ];
    // Whole-file fetches the player started (or a track change kept) outlive
    // their player otherwise; sign-out and shutdown must not leave one
    // running into a folder that is about to go. Closing is terminal: a fetch
    // still starting, or one the player re-requests after the cancel error,
    // never connects or writes (#720). Registered writers are not all there
    // is: the player's held writers and the crossfade deck's too.
    final lockCacheStops = [
      for (final source in _lockCacheWritersToClose())
        () async {
          source.onDownloadStart = null;
          // Observed at once: a failing close must not surface as unhandled
          // while the awaits below run, nor stop the others.
          try {
            await source.close();
          } on Object catch (error, stackTrace) {
            AppLogger.warning(
              'Closing a lock-cache writer failed: $error\n$stackTrace',
            );
          }
        }(),
    ];
    _focusRetryTimer?.cancel();
    _networkRetryTimer?.cancel();
    final projectionDisposal = _detachNavisAudioServiceHandler(this);
    _artCache?.dispose();
    _cancelCrossfade();
    _cancelRemotePlaybackStallWatchdog();
    _disposeRemotePrefetch();
    _positionPersistTimer?.cancel();
    _transportPersistTimer?.cancel();
    _reorderStepsTimer?.cancel();
    _cancelCachedExtentTimer();
    _radioStation = null;
    _radioMetadataService.dispose();
    await _networkRecoverySubscription?.cancel();
    await _disposeInactiveCrossfadeDeck();
    // As Stop: a tapped queue still loading is not retried.
    _userPlaybackIntent++;
    _carOverrides++;
    await _flushQueueItemsPersistence();
    // A close that runs long must not hold up the rest of disposal; a flush
    // slower than the cap may still land after dispose returns.
    await Future.wait(lockCacheStops)
        .timeout(const Duration(seconds: 2), onTimeout: () => const []);
    await _sidecarDownloader.dispose();
    _sidecarSongsById.clear();
    _sidecarStreamUris.clear();
    await _interruptionSubscription?.cancel();
    await _becomingNoisySubscription?.cancel();
    await _queueEmissionCounter?.cancel();
    await _disposePlayerListeners();
    // Listens to this handler's own state, not a player: only dispose ends it.
    await _remoteInfoResend?.cancel();
    _remoteInfoResend = null;
    await Future.wait(progressStops);
    _cacheProgressSubscriptions.clear();
    _rollingCacheActivities.clear();
    _cacheReceivedBytes.clear();
    _reportRollingCacheActivity?.call(const RollingCacheActivity.idle());
    if (_playerDisposalFuture == null) {
      await _persistSafely(
        () => _persistQueueState(closing: true),
        context: 'dispose handler',
      );
    }
    await _ensurePlayerDisposalStarted();
    await projectionDisposal;
    await _androidAutoBrowseNotifier.dispose();
    await _snapshotController.close();
    await _adjustmentController.close();
    await _equalizerController.close();
    await _transportVisualCueController.close();
    await _positionController.close();
    await _bufferStateController.close();
    await _radioStreamErrorController.close();
    await _loadFailureController.close();
    await _droppedSongsController.close();
    await _selectionStallController.close();
  }

  void beginTeardown() {
    unawaited(disposeHandler());
    unawaited(_ensurePlayerDisposalStarted());
  }

  // ---------------------------------------------------------------------------
  // Radio stream playback
  // ---------------------------------------------------------------------------

  @override
  Future<void> playRadioStream({
    required String stationId,
    required String stationName,
    required String streamUrl,
    String? homePageUrl,
  }) {
    _userPlaybackIntent++;
    if (!(_readRadioPlaybackAllowed?.call(Uri.parse(streamUrl)) ?? true)) {
      return Future<void>.error(const RadioPlaybackBlockedException());
    }
    _carOverrides++;
    // The station takes the old queue's place now: a tap that overtakes it
    // and fails must not bring that queue back.
    _replacedQueue = null;
    _admitLoadIntent(shouldPlay: true);
    // A stall timer armed for the previous connection must not reconnect
    // over this new selection.
    _cancelRemotePlaybackStallWatchdog();
    final generation = _supersedeQueueWork(isLoading: true);
    return _queueLane.run((token) async {
      try {
        await _ready;
        _checkQueueWorkCurrent(token, generation);
        final streamUri = Uri.tryParse(streamUrl);
        if (streamUri == null || !isHostedHttpUri(streamUri)) {
          throw ArgumentError('Radio streams require a hosted HTTP(S) URL.');
        }

        // If a stream is already active, stop the current player cleanly
        // before loading the new source.
        if (_radioStation != null) {
          await _runTimedPlayerOperation(
            generation: generation,
            operation: 'radio stop before switch',
            action: _player.stop,
            timeout: _playerResetTimeout,
          );
        }

        // Nothing saves the queue once the station is set (#1507).
        await _flushQueueItemsPersistence();
        // The last save of an edit failed or is still waiting.
        if (_hasQueue && _savedQueueIds == null) {
          await _saveQueueSongs('radio start');
        }
        _checkQueueWorkCurrent(token, generation);
        _restoredQueueIndex = null;
        _restoredQueuePosition = Duration.zero;
        // Invalidate old polls and ICY listeners before publishing the new
        // station, including while the new source is still loading.
        _radioMetadataService.stop();
        _radioStation = RadioStationMetadata(
          stationId: stationId,
          stationName: stationName,
          streamUrl: streamUrl,
          homePageUrl: homePageUrl,
        );
        await _syncPlayerAdjustments();

        // A station never ends, so it shows no loop state; the next queue
        // takes its mode from "When the queue ends" again.
        _desiredLoopMode = LoopMode.off;
        // A station keeps the saved queue, but not one that was cleared.
        if (_clearOwed && !_hasQueue) {
          await _playQueueDao.clearQueue();
          _savedQueueIds = null;
        }
        _clearOwed = false;
        _unlandedRow = null;
        _queueItems.clear();
        await _clearDeferredTail();
        _updateScrobbleSession(null);

        final radioMediaItem = MediaItem(
          id: 'radio:$stationId',
          title: stationName,
          artist: stationName,
          extras: <String, Object?>{'isRadio': true},
        );

        Future<void> apply() => _runTimedPlayerOperation(
          generation: generation,
          operation: 'radio source apply',
          action: () => _player.setAudioSource(
            _radioAudioSource(streamUri, radioMediaItem),
          ),
          timeout: _playerLoadTimeout,
        );
        // The player's float failure event can land before or after the apply
        // throws; while this flag is set the event listener leaves it to the
        // one retry below, so a refused float start reconnects exactly once.
        _radioStartApplying = generation;
        try {
          try {
            await apply();
          } on Object catch (error) {
            _checkQueueWorkCurrent(token, generation);
            if (!navisIsAndroidFloatOutputFailure(
              error,
              isAndroidRuntime: _debugAndroidRuntime ?? _isAndroidRuntime,
            )) {
              rethrow;
            }
            _floatOutputEnabled = false;
            _anomalies.event('reload', {'via': 'floatOutput', 'radio': true});
            await apply();
          }
        } on Object catch (error, stackTrace) {
          _checkQueueWorkCurrent(token, generation);
          AppLogger.error(
            'Failed to start radio stream on host=${Uri.tryParse(streamUrl)?.host}',
            error.runtimeType,
            stackTrace,
          );
          _completeQueueLoad(
            generation,
            failed: error is PlaybackLoadTimeoutException,
          );
          await _stopUnavailableRadio(token: token);
          throw const RadioPlaybackUnavailableException();
        } finally {
          _radioStartApplying = null;
        }

        _checkQueueWorkCurrent(token, generation);
        queue.add(<MediaItem>[radioMediaItem]);
        _setCurrentMediaItem(radioMediaItem);

        final azuraInfo = _tryExtractAzuracast(streamUrl);
        _radioMetadataService.startListening(
          stationId: stationId,
          azuracastApiUrl: azuraInfo?.$1,
          stationShortName: azuraInfo?.$2,
        );

        // Landed: a later failure must leave the station wanted.
        _wantedBeforeLoad = null;
        // A reconnect asked for during the start would reload this station.
        // One this source needs itself (it already failed or ended) stays.
        if ((_player.processingState != ProcessingState.idle &&
                _player.processingState != ProcessingState.completed) ||
            !_isSameStation(_pendingRadioRecovery?.station, _radioStation)) {
          _pendingRadioRecovery = null;
          _networkRetryTimer?.cancel();
          _networkRetries = 0;
        }
        // Pause may have been pressed while the station loaded.
        if (_requestedPlaying) unawaited(_playWithFocusRecovery());
        _broadcastPlaybackState();
        _completeQueueLoad(generation);
      } on RadioPlaybackUnavailableException {
        // Restoring the queue advances load ownership, but keeps this result.
        rethrow;
      } on OperationCancelledException {
        AppLogger.debug(
          'playRadioStream cancelled — superseded by newer command.',
        );
        // A station that stopped itself mid-start cancels this work without a
        // newer load generation; the no-op when superseded keeps this safe.
        _completeQueueLoad(generation);
      } on Object {
        if (token.isCancelled || !_isActiveLoadGeneration(generation)) return;
        _dropFailedLoadPlay();
        _completeQueueLoad(generation);
        rethrow;
      }
    });
  }

  @override
  Future<void> stopRadio() {
    _supersedeTransportIntent(shouldPlay: false);
    final generation = _supersedeQueueWork();
    // Phase 1: Stop radio and update the UI immediately. stopRadio() returns
    // when this phase completes so the caller (and the player bar) are
    // responsive without waiting for disk I/O.
    final stopPhase = _queueLane.run((token) async {
      await _ready;
      _checkQueueWorkCurrent(token, generation);

      if (_radioStation == null) {
        _completeQueueLoad(generation);
        return;
      }

      _radioStation = null;
      _radioMetadataService.stop();
      await _syncPlayerAdjustments();

      await _runTimedPlayerOperation(
        generation: generation,
        operation: 'stop radio stop',
        action: _player.stop,
        timeout: _playerResetTimeout,
      );
      await _runTimedPlayerOperation(
        generation: generation,
        operation: 'stop radio reset',
        action: () => _player.setAudioSources(const <AudioSource>[]),
        timeout: _playerResetTimeout,
      );
      queue.add(const <MediaItem>[]);
      _setCurrentMediaItem(null);

      _broadcastPlaybackState();
      _completeQueueLoad(generation);
    });

    // Phase 2: Restore the previous song queue asynchronously so stopRadio()
    // returns as soon as the player is stopped. The guard condition at the
    // start prevents the restore from clobbering a queue that the user has
    // already started (e.g. tapping a song immediately after stopping radio).
    unawaited(
      stopPhase
          .then((_) {
            // A newer command also ends the stop phase; the lane call would
            // drop its waiting work.
            if (!_isActiveLoadGeneration(generation)) return null;
            return _queueLane.run((token) async {
              _checkQueueWorkCurrent(token, generation);
              await _restorePreviousQueueAfterRadio(
                token,
                context: 'radio stop',
              );
            });
          })
          .catchError((_) {}),
    );

    return stopPhase;
  }

  /// The source a deck plays for a station: the same on the local and the
  /// remote deck (the cast presenter reads its URI and tag).
  AudioSource _radioAudioSource(Uri streamUri, MediaItem item) =>
      AudioSource.uri(
        streamUri,
        tag: item,
        options: const ProgressiveAudioSourceOptions(
          androidUseDefaultLoadErrorHandling: true,
        ),
      );

  MediaItem _mediaItemForRadioStation(RadioStationMetadata station) =>
      MediaItem(
        id: 'radio:${station.stationId}',
        title: station.nowPlayingTitle ?? station.stationName,
        artist: station.nowPlayingArtist ?? station.stationName,
        artUri: station.nowPlayingArtUrl == null
            ? null
            : Uri.tryParse(station.nowPlayingArtUrl!),
        extras: <String, Object?>{'isRadio': true},
      );

  @override
  void updateRadioMetadata({
    String? title,
    String? artist,
    String? artUrl,
    bool replaceMetadata = false,
  }) {
    // The composition root calls this on policy changes, including re-enable.
    // Metadata replacements originate in the service itself; refreshing its
    // policy here would recursively apply the same fallback.
    if (!replaceMetadata) _radioMetadataService.refreshPolicy();

    final current = _radioStation;
    if (current == null) {
      return;
    }

    // Compute what the new RadioStationMetadata fields would be.
    final nextTitle = replaceMetadata
        ? title
        : title ?? current.nowPlayingTitle;
    final nextArtist = replaceMetadata
        ? artist
        : artist ?? current.nowPlayingArtist;
    final candidateArtUrl = replaceMetadata
        ? artUrl
        : artUrl ?? current.nowPlayingArtUrl;
    final candidateUri = candidateArtUrl == null
        ? null
        : Uri.tryParse(candidateArtUrl);
    final nextArtUrl =
        candidateUri != null &&
            isHostedHttpUri(candidateUri) &&
            (_readRadioArtworkAllowed?.call(candidateUri) ?? false)
        ? candidateArtUrl
        : null;

    // Skip the broadcast when nothing actually changed — this prevents
    // unnecessary UI rebuilds during the Azuracast polling cycle when the
    // track hasn't changed between polls.
    if (nextTitle == current.nowPlayingTitle &&
        nextArtist == current.nowPlayingArtist &&
        nextArtUrl == current.nowPlayingArtUrl) {
      return;
    }

    _radioStation = RadioStationMetadata(
      stationId: current.stationId,
      stationName: current.stationName,
      streamUrl: current.streamUrl,
      homePageUrl: current.homePageUrl,
      nowPlayingTitle: nextTitle,
      nowPlayingArtist: nextArtist,
      nowPlayingArtUrl: nextArtUrl,
    );

    // Update the MediaItem for lock-screen / notification display. The art
    // URL was checked above; a refused one publishes no art, so the station
    // placeholder shows and AudioService has nothing to fetch.
    if (_queueReplacementMetadataAnchor == null) {
      _setCurrentMediaItem(_mediaItemForRadioStation(_radioStation!));
    }
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  /// Attempt to extract an Azuracast base URL and station short name from the
  /// stream URL.
  ///
  /// Azuracast stream URLs follow the pattern:
  ///   `https://<host>/listen/<station_short_name>/<format>`
  ///
  /// Returns `(baseUrl, stationShortName)` or `null` if detection fails.
  static (String, String)? _tryExtractAzuracast(String streamUrl) {
    // Try parsing the stream URL for /listen/{station}/ or /hls/{station}/
    // pattern (both are valid Azuracast stream URL formats).
    final uri = Uri.tryParse(streamUrl);
    if (uri != null && isHostedHttpUri(uri) && uri.pathSegments.length >= 2) {
      for (final prefix in <String>['listen', 'hls']) {
        final prefixIndex = uri.pathSegments.indexOf(prefix);
        if (prefixIndex >= 0 && prefixIndex + 1 < uri.pathSegments.length) {
          final stationName = uri.pathSegments[prefixIndex + 1];
          final baseUrl =
              '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
          return (baseUrl, stationName);
        }
      }
    }

    return null;
  }
}

/// The request identity players are built with. Mobile routes through
/// just_audio's loopback header proxy (see [NavisAudioHandler]'s player
/// builder); desktop talks to libmpv directly.
({String userAgent, bool useProxyForRequestHeaders}) playerRequestPolicy({
  required bool desktop,
}) => (
  userAgent: desktop ? 'Navis Desktop' : AppConstants.userAgent,
  useProxyForRequestHeaders: !desktop,
);
