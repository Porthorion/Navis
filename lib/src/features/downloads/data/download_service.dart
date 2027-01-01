import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, VoidCallback, visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:drift/drift.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/api/deezer_api_client.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/library/data/local_track_matcher.dart';
import 'package:navis/src/features/downloads/domain/backfill_progress.dart';
import 'package:navis/src/utils/metadata_normalization.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/daos/download_queue_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart'
    show BaseCacheManager;
import 'package:navis/src/features/downloads/data/download_path_identity.dart';
import 'package:navis/src/features/downloads/data/download_storage_capacity.dart';
import 'package:navis/src/features/downloads/data/rename_with_retry.dart';
import 'package:navis/src/features/downloads/domain/download_failure_message.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:navis/src/features/downloads/data/android_saf_storage.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/player/data/lyrics_resolver.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/utils/notifications/notification_localizations.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/utils/network_usage_meter.dart';
import 'package:navis/src/utils/notifications/download_notifier.dart';
import 'package:path/path.dart' as p;

/// Maximum number of automatic retries before marking a download as failed.
const int maxRetries = 3;

/// Songs the server refuses in a row before the queue stops asking.
const int _refusalLimit = 3;

/// Every audio suffix a Navidrome download can carry: downloads keep the
/// server's original suffix, so this is wider than what Navis plays itself.
const _audioExtensions = <String>{
  'mp3', 'flac', 'm4a', 'm4b', 'mp4', 'aac', 'alac', 'ogg', 'oga', 'opus', //
  'spx', 'wav', 'wma', 'mpc', 'ape', 'wv', 'aif', 'aiff', 'dsf', 'dff', //
  'tta', 'mka', 'webm', 'caf', '3gp', 'amr', 'ac3', 'dts', 'bin', 'aifc', //
  'asf', 'tak', 'shn', 'mp2', 'dsd',
};

typedef _RelocatedPermanentDownload = ({
  CachedTracksTableData entry,
  String storedFormat,
  String targetPath,
  bool sourceWasSaf,
});

typedef _SafRelocatedPermanentDownload = ({
  CachedTracksTableData entry,
  String locator,
  String format,
});

class _RecoveryCancelled implements Exception {
  const new();
}

/// Backfill re-arm state: at most one pass runs at a time
/// (tracked in [inFlight]); queue triggers reopen [done] only for local gaps.
class _BackfillGate {
  bool done = false;
  Future<void>? inFlight;
}

/// Priority of a quality change whose old file the person agreed to replace. It
/// names that file, so a record that points elsewhere by the time the change
/// finishes (merged song, import, moved file) is not covered. Always above
/// [replacesDownloadPriority].
int _confirmedPriority(String path) =>
    replacesDownloadPriority +
    1 +
    int.parse(
      sha1.convert(utf8.encode(path)).toString().substring(0, 12),
      radix: 16,
    );

/// Returns `true` if the rolling-cached track's quality is compatible with
/// the requested download quality, meaning we can promote instead of
/// re-downloading.
///
/// Rules:
/// * If both quality and format are null (original), a cached track with no
///   bitrate/format restriction (also original) is compatible.
/// * If a specific format is requested and matches the cached format, we
///   further check bitrate: if the cached bitrate is null (original) or ≥
///   the requested bitrate, the cache is at least as good.
/// * If no specific quality/format is requested (original download) the
///   cached entry is compatible when it is original: no bitrate, or the
///   song's own format at no less than its bitrate (see
///   [isOriginalQualityDownload]).
bool isCacheQualityCompatible(
  CachedTracksTableData cached,
  String? requestedQuality,
  String? requestedFormat, {
  SongsTableData? song,
}) {
  final requestedBitRate = requestedQuality != null
      ? int.tryParse(requestedQuality)
      : null;

  // User wants "original" quality (no transcoding).
  if (requestedBitRate == null && requestedFormat == null) {
    return isOriginalQualityDownload(
      format: cached.format,
      bitRate: cached.bitRate,
      songSuffix: song?.suffix,
      songBitRate: song?.bitRate,
    );
  }

  // Check format compatibility.
  if (requestedFormat != null &&
      !sameAudioFormat(cached.format, requestedFormat)) {
    return false;
  }

  // Check bitrate: cached must be ≥ requested (or original).
  if (requestedBitRate != null) {
    if (cached.bitRate == null) {
      // Cached at original quality — always ≥ any transcoded bitrate.
      return true;
    }
    return cached.bitRate! >= requestedBitRate;
  }

  return true;
}

/// Estimated size of [song] when downloaded at [quality] (kbps, or null for
/// the original file): the stored `size` for originals, otherwise
/// duration x bitrate.
int expectedDownloadBytes(SongsTableData song, String? quality) {
  if (quality == null && (song.size ?? 0) > 0) return song.size!;
  return (song.duration ?? 0) *
      (int.tryParse(quality ?? '') ?? song.bitRate ?? 320) *
      125;
}

/// One in-app download event: a drained batch ([completed] > 0) or a final
/// background [failure].
class DownloadNotice {
  const new complete(this.completed) : failure = null;
  const new failed(DownloadFailureReason this.failure) : completed = 0;

  final int completed;
  final DownloadFailureReason? failure;
}

/// Orchestrates permanent downloads of tracks from a Subsonic server.
///
/// Up to [kMaxConcurrentDownloads] transfers run at once (the user's setting,
/// one on cellular, none while paused). Each transfer streams to a part file
/// via Dio; only the network transfer runs in parallel. Finishing a download
/// (rename, tags, Android folder upload, database and folder index records)
/// runs one download at a time, so two finishes never race on the same
/// folder index or file name.
///
/// Key design decisions:
/// * Downloads survive library sync — the `cached_tracks` table has no FK to
///   `songs`, so deleting + re-inserting songs during sync does not destroy
///   download records.
/// * Batch enqueue — `enqueueAlbum` / `enqueuePlaylist` collect all songIds,
///   dedup in-memory against a single batch DB query, then bulk-insert in one
///   transaction. This avoids the O(3n) sequential queries of the old design.
/// * Auto-retry with exponential backoff — failed downloads are retried up to
///   [maxRetries] times before being marked as permanently failed.
/// * All file I/O uses async methods (no `Sync` calls) to avoid blocking the
///   event loop.
class DownloadService {
  new({
    required this._appSettingsDao,
    required CacheDao cacheDao,
    required this._downloadQueueDao,
    required LibraryDao libraryDao,
    required this._sourceFor,
    required this._isConnected,
    required this._readWifiOnly,
    required this._readIsWifi,
    bool Function()? readIsOnline,
    Future<int?> Function(String)? readFreeBytes,
    required bool Function() readCustomDownloadFolderEnabled,
    required String? Function() readCustomDownloadFolderPath,
    required this._lrclibClient,
    required this._readCoverArtCacheManager,
    bool Function()? readLyricsAllowed,
    bool Function()? readDeezerArtworkAllowed,
    this._deezerClient,
    this._deezerDio,
    bool Function(Uri)? allowsArtworkUri,
    String? Function()? readProfileIdentity,
    AppLocalizations Function()? readLocalizations,
    this._reportNetworkUsage,
    Future<Directory> Function()? readApplicationSupportDirectory,
    Future<Directory> Function()? readApplicationDocumentsDirectory,
    this._readDatabaseFile,
    this._damage,
    PermanentArtworkStore? artworkStore,
    Future<void> Function(Directory)? validateCustomRoot,
    this.folderRecheckInterval = const Duration(seconds: 5),
    this.playbackHoldLimit = const Duration(seconds: 15),
    this.unconfirmedDamageRetry = const Duration(seconds: 30),
    Dio? dio,
    bool? isAndroid,
    bool? isIOS,
    this._rejectsCustomFolder = cloneRejectsDownloadFolder,
    this._resolveLibraryIds,
    this._ownsProgressNotification = true,
  }) : _readIsOnline = readIsOnline ?? (() => true),
       _readFreeBytes = readFreeBytes ?? downloadStorageFreeBytes,
       _cacheDao = cacheDao,
       _libraryDao = libraryDao,
       _readSupportDirectory = readApplicationSupportDirectory,
       _isIOS = isIOS ?? Platform.isIOS,
       // iOS has no custom folder: an old persisted choice is ignored.
       _readCustomDownloadFolderEnabled = (isIOS ?? Platform.isIOS)
           ? (() => false)
           : readCustomDownloadFolderEnabled,
       _readCustomDownloadFolderPath = (isIOS ?? Platform.isIOS)
           ? (() => null)
           : readCustomDownloadFolderPath,
       _readLyricsAllowed = readLyricsAllowed ?? (() => true),
       _readDeezerArtworkAllowed = readDeezerArtworkAllowed ?? (() => false),
       _allowsArtworkUri = allowsArtworkUri ?? ((_) => false),
       _readLocalizations =
           readLocalizations ?? (() => resolveNotificationLocalizations(null)),
       _dio = dio ?? Dio(),
       _artworkStore =
           artworkStore ??
           PermanentArtworkStore(
             readApplicationSupportDirectory: readApplicationSupportDirectory,
             dio: dio,
           ),
       _isAndroid = isAndroid ?? Platform.isAndroid,
       _permanentPathResolver = PermanentDownloadPathResolver(
         validateCustomRoot: validateCustomRoot,
         readCustomDownloadFolderEnabled: readCustomDownloadFolderEnabled,
         readCustomDownloadFolderPath: readCustomDownloadFolderPath,
         readApplicationSupportDirectory: readApplicationSupportDirectory,
         readApplicationDocumentsDirectory: readApplicationDocumentsDirectory,
         isIOS: isIOS,
       ),
       _permanentDownloadImportService = PermanentDownloadImportService(
         cacheDao: cacheDao,
         libraryDao: libraryDao,
         readProfileIdentity: readProfileIdentity ?? (() => null),
       );

  /// Maps remote catalog copies (`ext-`) to the library song they duplicate
  /// (remote id to library id). Null leaves every id as given.
  final Future<Map<String, String>> Function(Iterable<String>)?
  _resolveLibraryIds;

  final AppSettingsDao _appSettingsDao;
  final CacheDao _cacheDao;
  final DownloadQueueDao _downloadQueueDao;
  final LibraryDao _libraryDao;
  final SourceFor _sourceFor;

  /// Whether any server is connected; [_sourceFor] says which owns an id.
  final bool Function() _isConnected;
  final bool Function() _readWifiOnly;
  final bool Function() _readIsWifi;
  final bool Function() _readIsOnline;
  final Future<int?> Function(String) _readFreeBytes;
  final Map<int, int> _spaceReservations = {};
  int _spaceRequired = 0;
  bool _providerSpaceExhausted = false;
  static const _spaceMargin = 16 * 1024 * 1024;
  final bool _isIOS;
  final Future<Directory> Function()? _readSupportDirectory;
  final bool Function() _readCustomDownloadFolderEnabled;
  final String? Function() _readCustomDownloadFolderPath;
  final LrclibClient _lrclibClient;

  /// Resolves notification strings when a notification is raised.
  final AppLocalizations Function() _readLocalizations;

  /// Whether lyrics prefetch may use LRCLIB, per the integration policy.
  final bool Function() _readLyricsAllowed;
  final bool Function() _readDeezerArtworkAllowed;
  final bool Function(Uri) _allowsArtworkUri;
  final DeezerApiClient? _deezerClient;
  final Dio? _deezerDio;
  final BaseCacheManager Function() _readCoverArtCacheManager;
  final NetworkUsageReporter? _reportNetworkUsage;

  /// False for the background worker's backfill-only service: it posts no
  /// progress notification, so stopping it must not clear the app's own.
  final bool _ownsProgressNotification;
  final Dio _dio;
  final bool _isAndroid;

  /// Folders this build must not use as the custom download folder (the
  /// user's own folders in a clone diagnostics build).
  final bool Function(String path) _rejectsCustomFolder;
  final PermanentDownloadPathResolver _permanentPathResolver;
  final PermanentDownloadImportService _permanentDownloadImportService;
  final AndroidSafStorage _safStorage = const AndroidSafStorage();
  final PermanentArtworkStore _artworkStore;

  @visibleForTesting
  final Duration folderRecheckInterval;
  Timer? _folderRecheckTimer;
  final Duration playbackHoldLimit;

  /// How long a stand-down on an unconfirmed damage error waits before the
  /// pump runs again: with no damage record there is no repair to wait for.
  @visibleForTesting
  final Duration unconfirmedDamageRetry;
  Timer? _playbackHoldTimer;
  String? _playbackHoldSongId;

  /// Completed when the active playback hold ends; non-null exactly while
  /// [_playbackHoldTimer] is.
  Completer<void>? _playbackHoldReleased;

  /// New workers wait while a song's stream loads, at most [playbackHoldLimit]
  /// once per track. Running workers continue.
  void yieldToPlayback({required bool loading, String? songId}) {
    if (!loading) return _releasePlaybackHold();
    if (_playbackHoldTimer != null || songId == _playbackHoldSongId) return;
    _playbackHoldSongId = songId;
    _playbackHoldReleased = Completer<void>();
    _playbackHoldTimer = Timer(playbackHoldLimit, _releasePlaybackHold);
  }

  void _releasePlaybackHold() {
    final timer = _playbackHoldTimer;
    if (timer == null) return;
    timer.cancel();
    _playbackHoldTimer = null;
    _playbackHoldReleased!.complete();
    _playbackHoldReleased = null;
    if (!_stopped) unawaited(_processNext());
  }

  /// Waits while a song's stream load holds new work, so background
  /// backfills never compete with a stream load. Bounded by the hold itself:
  /// [playbackHoldLimit], an explicit release, or teardown.
  Future<void> _waitForPlaybackHold() async {
    while (!_stopped && _playbackHoldTimer != null) {
      await _playbackHoldReleased!.future;
    }
  }

  @visibleForTesting
  bool get holdingForPlayback => _playbackHoldTimer != null;

  DownloadFolderProblem? _folderProblem;
  int _folderCheckGeneration = 0;

  /// The generation of the unanswered check that may lift any space hold: a try
  /// again, or a check that overtook one.
  int? _repairGeneration;
  bool _disposed = false;
  final _folderChanges = StreamController<DownloadFolderProblem?>.broadcast();
  final _folderNotices = StreamController<DownloadFolderProblem>.broadcast();
  bool _folderNoticeSent = false;
  final _downloadNotices = StreamController<DownloadNotice>.broadcast();
  int _completedSinceNotice = 0;
  bool _folderActionRequired = false;

  /// Set from a return to the app that rechecks a permission hold until the
  /// user acts, a download finishes or another kind of problem holds: the
  /// refusal stays theirs and is not announced again.
  bool _returnCheck = false;

  /// Songs refused (HTTP 401/403) since a transfer last finished. A hold leaves
  /// it one short of [_refusalLimit], so the next refusal holds again. An
  /// explicit action and a drained queue start it over.
  int _refusals = 0;

  /// The refusal hold was announced: meeting it again on a return is quiet.
  bool _refusalAnnounced = false;

  /// Rows whose finished file the last recovery could not read: they wait for
  /// the next recovery instead of being downloaded over.
  final Set<int> _unreadableFinishes = <int>{};

  /// Journaled queue rows whose worker found no owner: not picked again until
  /// their server is connected.
  final Set<int> _awaitingOwner = <int>{};

  /// Songs and covers a backfill pass left out for want of an owner.
  final Set<String> _skippedUnowned = <String>{};

  @visibleForTesting
  DownloadFolderProblem? get folderProblem => _folderProblem;
  Stream<DownloadFolderProblem?> get folderChanges => Stream.multi((sink) {
    final subscription = _folderChanges.stream.listen(
      sink.add,
      onDone: sink.close,
    );
    sink.add(_folderProblem);
    sink.onCancel = subscription.cancel;
  });

  Stream<DownloadFolderProblem> get folderNotices => _folderNotices.stream;

  /// In-app "Download Complete" (one per drained batch) and "Download Failed"
  /// events; the shell turns them into categorised notices.
  Stream<DownloadNotice> get downloadNotices => _downloadNotices.stream;

  /// Emits the batch notice once nothing is queued or running and at least
  /// one download finished since the last one.
  Future<void> _noticeIfDrained() async {
    if (_completedSinceNotice == 0 || _workers.isNotEmpty || _disposed) return;
    final queued = await _downloadQueueDao.getQueuedItems();
    // Songs that wait for their server do not hold back the notice.
    if (_disposed || !queued.every(_awaitsOwner)) return;
    if (_completedSinceNotice == 0 || _workers.isNotEmpty || _disposed) return;
    _downloadNotices.add(DownloadNotice.complete(_completedSinceNotice));
    _completedSinceNotice = 0;
  }

  void _setFolderProblem(
    DownloadFolderProblem? problem, {
    bool recheck = true,
    bool cancelTransfers = true,
  }) {
    if (_disposed) return;
    // A refusal found by the check on return is still the user's to repair.
    final waitsForUser =
        !recheck ||
        (_returnCheck && problem == DownloadFolderProblem.inaccessible);
    // Only the user ends a hold that waits for them, never another problem
    // that Navis checks by itself. A real folder problem does replace a server
    // refusal, which says nothing about the folder.
    if (_folderActionRequired &&
        problem != null &&
        !waitsForUser &&
        _folderProblem != DownloadFolderProblem.serverRefused) {
      return;
    }
    _folderRecheckTimer?.cancel();
    _folderActionRequired = problem != null && waitsForUser;
    // A check that is still running began before this failure: its answer must
    // not lift the hold, or the same download starts over at once.
    if (_folderActionRequired) _folderCheckGeneration++;
    if (_folderProblem != problem) {
      // A refusal hold lifted to ask once more is no news when it returns;
      // any other problem found after that is.
      final quiet =
          _returnCheck ||
          (_folderProblem == DownloadFolderProblem.serverRefused &&
              _refusalAnnounced);
      if (_folderProblem == null &&
          problem != DownloadFolderProblem.serverRefused &&
          _refusalAnnounced &&
          !_returnCheck) {
        _folderNoticeSent = false;
      }
      // Only a refusal found again after a quiet lift stays unannounced.
      if (_folderProblem == null &&
          problem != DownloadFolderProblem.inaccessible) {
        _endReturnCheck();
      }
      _folderProblem = problem;
      if (problem == null && !quiet) _folderNoticeSent = false;
      _folderChanges.add(problem);
    }
    if (problem != DownloadFolderProblem.noSpace) {
      _spaceRequired = 0;
      _providerSpaceExhausted = false;
    }
    if (problem != null) {
      _trackBackgroundTask(_recordQueueHold());
      _retryTimer?.cancel();
      if (cancelTransfers) _cancelTransfers(_CancelReason.requeue);
      if (!waitsForUser && !_stopped) {
        // Probe availability only; queued items never accrue failure retries.
        _folderRecheckTimer = Timer(folderRecheckInterval, () {
          unawaited(processQueuedDownloads());
        });
      }
    }
  }

  Future<bool> _checkDownloadFolder({bool explicitRepair = false}) async {
    if (explicitRepair) _folderActionRequired = false;
    // Under a server refusal the folder is still checked, for a problem of its
    // own.
    if (_folderActionRequired &&
        _folderProblem != DownloadFolderProblem.serverRefused) {
      return false;
    }
    // The newest check wins, so one that overtakes a try again takes it over.
    final repair =
        explicitRepair || _repairGeneration == _folderCheckGeneration;
    final takenOver = repair && !explicitRepair;
    final generation = ++_folderCheckGeneration;
    if (repair) _repairGeneration = generation;
    // Not part of the try below: an error here says nothing about a folder.
    if (!_readCustomDownloadFolderEnabled()) {
      try {
        return await _recheckSpaceHold(repair: repair, takenOver: takenOver);
      } finally {
        if (_repairGeneration == generation) _repairGeneration = null;
      }
    }
    final path = _readCustomDownloadFolderPath()?.trim();
    try {
      if (path == null || path.isEmpty) {
        throw const DownloadFolderUnavailableException(
          DownloadFolderProblem.unset,
        );
      }
      if (_isSafRoot(path)) {
        final tree = await _safStorage.validateWritableTree(path);
        if (!tree.canRead || !tree.canWrite || !tree.canReplace) {
          throw const DownloadFolderUnavailableException(
            DownloadFolderProblem.inaccessible,
          );
        }
      } else {
        final root = await _permanentPathResolver.resolveRootFor(
          customDownloadFolderEnabled: true,
          customDownloadFolderPath: path,
        );
        await _refuseBareMountPoint(root);
      }
      if (generation != _folderCheckGeneration || _disposed) {
        return _folderProblem == null ||
            _folderProblem == DownloadFolderProblem.serverRefused;
      }
      return await _recheckSpaceHold(repair: repair, takenOver: takenOver);
    } on DownloadFolderUnavailableException catch (error) {
      if (generation == _folderCheckGeneration) {
        if (_isNoSpaceError(error)) {
          _providerSpaceExhausted = _isSafRoot(path);
          _spaceRequired = _spaceMargin;
          _setFolderProblem(DownloadFolderProblem.noSpace);
        } else {
          _setFolderProblem(error.problem);
        }
      }
    } on FileSystemException catch (error) {
      if (generation == _folderCheckGeneration) {
        if (_isNoSpaceError(error)) {
          _providerSpaceExhausted = _isSafRoot(path);
          _spaceRequired = _spaceMargin;
          _setFolderProblem(DownloadFolderProblem.noSpace);
        } else {
          _setFolderProblem(DownloadFolderProblem.inaccessible);
        }
      }
    } finally {
      if (_repairGeneration == generation) _repairGeneration = null;
    }
    return false;
  }

  /// An unmounted drive or share can leave its mount point behind as an empty
  /// folder. That is not the download folder: nothing may be judged by it or
  /// written to it. An index alone is no proof (an older version could write
  /// one onto the mount point), only one that lists a recorded download is.
  Future<bool> _isBareMountPoint(Directory root) async {
    // Hidden files (the index, another check's write probe) are not music.
    if (_isIOS ||
        await root
            .list(followLinks: false)
            .any((entry) => !p.basename(entry.path).startsWith('.'))) {
      return false;
    }
    final identity = await DownloadRootIdentity.resolve(root.path);
    final recorded = [
      for (final entry in await _cacheDao.getPermanentEntries())
        if (identity.keyFor(entry.filePath) case final key?)
          identity.lookupKey(key),
    ];
    return recorded.isNotEmpty &&
        !recorded.any(
          _permanentDownloadImportService.indexedKeys(identity).contains,
        );
  }

  Future<void> _refuseBareMountPoint(Directory root) async {
    if (await _isBareMountPoint(root)) {
      throw const DownloadFolderUnavailableException(
        DownloadFolderProblem.missing,
      );
    }
  }

  Future<bool> _holdForFolderFailure(
    FileSystemException error, {
    bool providerWrite = false,
  }) async {
    if (_isNoSpaceError(error)) {
      // A check that is still running began before this failure.
      _folderCheckGeneration++;
      _providerSpaceExhausted = _providerSpaceExhausted || providerWrite;
      _spaceRequired =
          _spaceMargin +
          _spaceReservations.values.fold<int>(0, (a, b) => a + b);
      _setFolderProblem(DownloadFolderProblem.noSpace);
      return true;
    }
    if (_isPermissionError(error)) {
      _setFolderProblem(DownloadFolderProblem.inaccessible, recheck: false);
      return true;
    }
    if (!_readCustomDownloadFolderEnabled()) return false;
    if (!await _checkDownloadFolder()) return true;
    return false;
  }

  /// A refused read of a stored download says something about that one file
  /// while the folder itself checks out: true, and nothing is held for it.
  Future<bool> _refusesOneFileOnly(FileSystemException error) async {
    if (!_isPermissionError(error) ||
        !(await _checkDownloadFolder() ||
            _folderProblem == DownloadFolderProblem.noSpace)) {
      return false;
    }
    AppLogger.warning(
      'DownloadService: skipped an unreadable file '
      '(error ${error.osError?.errorCode}).',
    );
    return true;
  }

  bool _isNoSpaceError(FileSystemException error) =>
      (Platform.isWindows && !_isAndroid
              ? const [39, 112]
              : const [28, 69, 122])
          .contains(error.osError?.errorCode);

  bool _isPermissionError(FileSystemException error) =>
      (Platform.isWindows ? const [1, 5, 13] : const [1, 13]).contains(
        error.osError?.errorCode,
      );

  DownloadFailureReason? get _holdReason => switch (_folderProblem) {
    DownloadFolderProblem.noSpace => DownloadFailureReason.noSpace,
    DownloadFolderProblem.inaccessible => DownloadFailureReason.permission,
    DownloadFolderProblem.unset ||
    DownloadFolderProblem.missing => DownloadFailureReason.folderUnavailable,
    DownloadFolderProblem.serverRefused => DownloadFailureReason.serverError,
    null => null,
  };

  /// A server is connected, but not the one that owns [item]'s song. Such a row
  /// stays queued untouched. With no server at all this is false, and the row
  /// fails as usual. A finished file needs no server, so its row is still
  /// picked once.
  bool _awaitsOwner(DownloadQueueTableData item) {
    final songId = item.songId;
    return songId != null &&
        _isConnected() &&
        _sourceFor(songId) == null &&
        (!hasFinishedJournal(item) || _awaitingOwner.contains(item.id));
  }

  Future<void> _recordQueueHold() async {
    final reason = _holdReason;
    if (reason == null) return;
    for (final item in await _downloadQueueDao.getQueuedItems()) {
      if (_disposed || _holdReason != reason) return;
      // A finished file that cannot be read keeps saying so.
      // A row that waits for its server is left as it is.
      if (_unreadableFinishes.contains(item.id) ||
          _awaitsOwner(item) ||
          (item.failureReason != null && hasFinishedJournal(item))) {
        continue;
      }
      await _downloadQueueDao.recordFailure(
        item.id,
        reason,
        status: DownloadStatus.queued,
      );
    }
  }

  /// Free bytes where downloads are stored; null when the platform cannot say.
  Future<int?> freeBytes() async => _readFreeBytes(await _capacityDirectory());

  Future<String> _capacityDirectory() async =>
      (_isSafRoot(_readCustomDownloadFolderPath())
              ? await _permanentPathResolver.resolveDefaultRoot()
              : await _permanentDirectory())
          .path;

  Future<bool> _recheckSpaceHold({
    required bool repair,
    required bool takenOver,
  }) async {
    // No folder check lifts a hold that waits for the user. Under a server
    // refusal the folder itself is usable.
    if (_folderActionRequired) {
      return _folderProblem == DownloadFolderProblem.serverRefused;
    }
    if (_folderProblem == DownloadFolderProblem.noSpace) {
      if (_providerSpaceExhausted && !repair) {
        _setFolderProblem(
          DownloadFolderProblem.noSpace,
          cancelTransfers: false,
        );
        return false;
      }
      final generation = _folderCheckGeneration;
      final free = await _readFreeBytes(await _capacityDirectory());
      // A newer failure or check has the say.
      if (generation != _folderCheckGeneration) return _folderProblem == null;
      if ((free == null && !repair) ||
          (free != null && free < _spaceRequired)) {
        _setFolderProblem(
          DownloadFolderProblem.noSpace,
          cancelTransfers: false,
        );
        return false;
      }
    }
    final resume = takenOver && _folderProblem != null;
    _setFolderProblem(null);
    // The overtaken try again may be past its own resume, or never answer.
    if (resume) unawaited(_processNext());
    return true;
  }

  Future<bool> _checkSpace(int expected, {bool notice = false}) async {
    final reserved = _spaceReservations.values.fold<int>(0, (a, b) => a + b);
    final required = expected + expected ~/ 10 + reserved + _spaceMargin;
    final free = await _readFreeBytes(await _capacityDirectory());
    // A problem reported while measuring has the say.
    if (_folderProblem != null &&
        _folderProblem != DownloadFolderProblem.noSpace) {
      return false;
    }
    if (free == null || free >= required) return true;
    // A batch warning must not require room for the entire album to resume.
    // Workers recheck their own reservation when space is freed.
    _spaceRequired = _spaceMargin + (notice ? 1 : expected + expected ~/ 10);
    _setFolderProblem(DownloadFolderProblem.noSpace, cancelTransfers: false);
    // A hold that waits for the user keeps its own reason.
    if (notice &&
        !_folderNoticeSent &&
        _folderProblem == DownloadFolderProblem.noSpace) {
      _folderNoticeSent = true;
      _folderNotices.add(DownloadFolderProblem.noSpace);
    }
    return false;
  }

  /// "Downloads waiting" notifications posted, for tests.
  @visibleForTesting
  int heldNotices = 0;

  /// "Download failed" notifications posted, for tests.
  @visibleForTesting
  int songNotices = 0;

  /// The user came back to the app, perhaps after giving access back: one
  /// check of a permission hold. Still refused, it waits for the next return.
  Future<void> recheckAfterReturn() async {
    // Files are being moved: the hold waits for the next return.
    if (_maintenanceInProgress) return;
    if (_folderActionRequired) {
      // [_returnCheck] is about a folder; a refusal has [_refusalAnnounced].
      if (_folderProblem != DownloadFolderProblem.serverRefused) {
        _returnCheck = true;
      }
      await _repairDownloadFolder();
    }
    await processQueuedDownloads();
  }

  /// A desktop window got focus again: only a hold that waits for the user is
  /// worth a look, not every switch between windows. A server refusal is not:
  /// each look would ask the server and fail one more song.
  Future<void> recheckHeldFolder() async {
    if (_folderActionRequired &&
        _folderProblem != DownloadFolderProblem.serverRefused) {
      await recheckAfterReturn();
    }
  }

  /// Rechecks after a folder choice, storage switch or explicit resume request.
  Future<void> refreshDownloadFolder() {
    _endRefusals();
    _endReturnCheck();
    return _repairDownloadFolder();
  }

  void _endReturnCheck() {
    // The folder came back quietly; a later problem is news again.
    if (_returnCheck && _folderProblem == null) _folderNoticeSent = false;
    _returnCheck = false;
  }

  /// The refusals are over: the next refusal hold is news.
  void _endRefusals() {
    // A quiet lift left the in-app notice marked as sent.
    if (_refusalAnnounced && _folderProblem == null) _folderNoticeSent = false;
    _refusals = 0;
    _refusalAnnounced = false;
  }

  Future<void> _repairDownloadFolder() async {
    if (_standDown()) return;
    if (await _checkDownloadFolder(explicitRepair: true)) {
      await _recoverStartup();
    }
    await _processNext();
  }

  Future<bool> _checkRequestedFolder() async {
    final usable = await _checkDownloadFolder();
    // A server refusal holds a usable folder's queue, and is said here too.
    if (!_folderNoticeSent && !_disposed && _folderProblem != null) {
      _folderNoticeSent = true;
      _folderNotices.add(_folderProblem!);
    }
    return usable;
  }

  /// Closes app-lifetime observations after workers have stopped.
  Future<void> dispose() async {
    _disposed = true;
    _folderCheckGeneration++;
    await stopAndWait();
    await _folderChanges.close();
    await _folderNotices.close();
    await _downloadNotices.close();
    await _backfillChanges.close();
  }

  StreamSubscription<List<DownloadQueueTableData>>? _queueSubscription;
  final List<StreamSubscription<Object>> _settingsSubscriptions =
      <StreamSubscription<Object>>[];
  bool _maintenanceInProgress = false;
  bool _stopped = false;
  bool _paused = false;
  int _maxConcurrent = kDefaultConcurrentDownloads;

  /// True until the saved value is read or the user chooses one. The pump
  /// starts nothing before [_loadQueueSettings].
  bool _pausedUnread = true;
  bool _concurrencyUnread = true;

  /// Re-entrancy guard for [_processNext]; a request made while it runs is
  /// remembered in [_pumpRequested] and served before it returns.
  bool _pumping = false;
  bool _pumpRequested = false;

  /// Queue ids claimed by a running worker, with the worker's future.
  final Map<int, Future<void>> _workers = <int, Future<void>>{};

  /// Cancel tokens of transfers in flight, by queue id.
  final Map<int, CancelToken> _activeTransfers = <int, CancelToken>{};

  /// Why a claimed item is being cancelled, by queue id.
  final Map<int, _CancelReason> _cancelReasons = <int, _CancelReason>{};

  /// Failed items wait here until their backoff elapses, by queue id.
  final Map<int, DateTime> _retryNotBefore = <int, DateTime>{};
  Timer? _retryTimer;

  /// Destination paths of transfers in flight, so two concurrent songs with
  /// the same artist and title never resolve to the same file.
  final Set<String> _reservedDownloadPaths = <String>{};

  /// Serializes the finishing step of concurrent downloads.
  Future<void>? _finalizeTail;

  /// Bytes received per transfer in flight, for the progress notification.
  final Map<int, ({String title, int received, int total})> _transferProgress =
      <int, ({String title, int received, int total})>{};

  /// Where the database file lives, to find `<db>.readopt`. Null (or a null
  /// answer, a database without a file): no gate.
  final Future<File?> Function()? _readDatabaseFile;

  /// The database's proven damage, or null (no gate). While set, every path
  /// stands down quietly and resumes once the repair clears it.
  final ValueListenable<DatabaseDamage?>? _damage;
  VoidCallback? _repairWatch;
  bool _wasStarted = false;

  /// Whether to stand down: the database is damaged, or [error] is the damage
  /// surfacing. Registers the one-shot resume for when the damage clears.
  bool _standDown([Object? error]) {
    final damage = _damage;
    if (damage == null || !databaseStandsDown(damage, 'downloads', error)) {
      return false;
    }
    if (!_wasStarted || _stopped || _disposed) return true;
    void resume() {
      _retryTimer?.cancel();
      if (_stopped || _disposed) return;
      // Damage proven after an unconfirmed error: the watch covers it.
      if (damage.value != null) {
        _standDown();
        return;
      }
      _unwatchRepair();
      _trackBackgroundTask(
        _queueSubscription == null ? start() : _resumeAfterRepair(),
      );
    }

    if (damage.value == null) {
      // Corruption the file check has not (yet) confirmed: nothing will clear,
      // so the pump re-arms once later; a repeat error re-arms it again.
      if (!(_retryTimer?.isActive ?? false)) {
        _retryTimer = Timer(unconfirmedDamageRetry, resume);
      }
    } else if (_repairWatch == null) {
      _repairWatch = () {
        if (damage.value == null) resume();
      };
      damage.addListener(_repairWatch!);
    }
    return true;
  }

  /// Workers running when the damage hit never wrote their result; their rows
  /// still say `downloading`, which the pump does not read.
  Future<void> _resumeAfterRepair() async {
    await _requeueStuckDownloads();
    await _processNext();
  }

  Future<int> _requeueStuckDownloads() async {
    final keepJournaled = await _cacheDao.attachedDatabase
        .hasUnverifiedContainerPaths();
    return await _downloadQueueDao.requeueStuckDownloads(
      keepJournaled: keepJournaled,
      except: _workers.keys,
    );
  }

  void _unwatchRepair() {
    final watch = _repairWatch;
    if (watch != null) _damage?.removeListener(watch);
    _repairWatch = null;
  }

  void _onStreamError(Object error, StackTrace stack) {
    if (!_standDown(error)) Error.throwWithStackTrace(error, stack);
  }

  Future<void>? _startInFlight;
  Future<void>? _recoveryInFlight;
  int _lifecycleGeneration = 0;
  bool _startupRecoveryPending = false;
  final Set<Future<void>> _backgroundTasks = <Future<void>>{};
  final Set<Future<void>> _pendingProgressWrites = <Future<void>>{};

  /// The player's queue: it may have a replaced download's old file loaded.
  List<String> _playerQueue = const <String>[];

  @visibleForTesting
  List<String> get playerQueue => _playerQueue;

  /// Replaced files kept for a queued song, by path.
  // ponytail: in memory only, so a restart first leaves the old file behind.
  // 2.0 upgrade: keep the list stored.
  final Map<String, ({String songId, bool confirmed})> _replacedInQueue = {};

  /// Keeps replaced files while their song is in the player's queue, and
  /// deletes them once it has left.
  void retainForPlayback(List<String> queueSongIds) {
    _playerQueue = queueSongIds;
    for (final path in _replacedInQueue.keys.toList()) {
      _trackBackgroundTask(_releaseReplaced(path));
    }
  }

  /// Deletes a replaced file once the player's queue has neither the id its
  /// song had nor the one it has now: a join can come before or after this.
  Future<void> _releaseReplaced(String path) async {
    try {
      final old = _replacedInQueue[path];
      if (old == null || _playerQueue.contains(old.songId)) return;
      final id = await _cacheDao.attachedDatabase.songIdentityDao
          .resolveCanonicalId(old.songId);
      // Read again: the queue, the entry or another call may have moved on.
      if (_replacedInQueue[path] != old ||
          _playerQueue.contains(old.songId) ||
          _playerQueue.contains(id)) {
        return;
      }
      _replacedInQueue.remove(path);
      await _deleteReplaced(id, path, confirmed: old.confirmed);
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Replaced download kept: ${error.runtimeType}',
      );
    }
  }

  /// Start listening to the download queue and automatically process items.
  ///
  /// Recovers any items stuck in `downloading` status from a previous crash.
  Future<void> start() {
    _wasStarted = true;
    return _startInFlight ??= _startQuietly().whenComplete(() {
      _startInFlight = null;
    });
  }

  Future<void> _startQuietly() async {
    if (_standDown()) return;
    try {
      await _start();
    } on Object catch (error) {
      if (!_standDown(error)) rethrow;
    }
  }

  Future<void> _start() async {
    _stopped = false;
    _lifecycleGeneration++;
    _pausedUnread = _concurrencyUnread = true;
    await _migrateUnsafeAndroidCustomFolder();
    _startupRecoveryPending = true;
    if (await _checkDownloadFolder()) await _recoverStartup();
    if (_stopped) return;

    // Best-effort lyrics and cover art backfill for already-downloaded songs;
    // a pass blocked by a gate re-arms from processQueuedDownloads().
    _pumpBackfills();

    // Read before the queue subscription starts, so a paused queue never
    // begins a transfer while the setting streams are still loading.
    await _loadQueueSettings();
    if (_stopped) return;
    await _startSettingsSubscriptions();

    if (!_stopped) {
      await _startQueueSubscription();
    }
    // A repair that was interrupted before re-adoption finished resumes here.
    if (!_stopped) unawaited(_readoptWhenCatalogReady());
  }

  /// Reads the saved Pause and number of downloads; a value chosen meanwhile
  /// wins. Unreadable settings count as not paused, so the queue still runs.
  Future<void> _loadQueueSettings() async {
    AppSettingsTableData? settings;
    try {
      settings = await _appSettingsDao.getSettings();
    } on Object catch (error) {
      // A damaged database says nothing about Pause: the caller stands down.
      if (_standDown(error)) rethrow;
      AppLogger.warning(
        'DownloadService: saved queue settings unreadable: '
        '${error.runtimeType}.',
      );
    }
    if (_pausedUnread) _paused = settings?.downloadsPaused ?? false;
    if (_concurrencyUnread) {
      _maxConcurrent = sanitizeConcurrentDownloads(
        settings?.maxConcurrentDownloads,
      );
    }
    _pausedUnread = _concurrencyUnread = false;
  }

  void _checkRecovery(int? generation) {
    if (generation != null &&
        (_stopped || _disposed || generation != _lifecycleGeneration)) {
      throw const _RecoveryCancelled();
    }
  }

  Future<void> _recoverStartup() {
    if (!_startupRecoveryPending || _stopped || _disposed) {
      return Future.value();
    }
    final generation = _lifecycleGeneration;
    return _recoveryInFlight ??=
        (() async {
          try {
            await _removePartialDownloads(generation);
            _checkRecovery(generation);
            await _reconcileFinishedDownloads(generation);
            _checkRecovery(generation);
            if (_folderProblem != null) return;
            await _reconcileMissingDownloads(generation);
            _checkRecovery(generation);
            if (_folderProblem != null) return;
            await _requeueStuckDownloads();
            _checkRecovery(generation);
            await _normalizePermanentDownloads(generation);
            _checkRecovery(generation);
            _startupRecoveryPending = false;
          } on _RecoveryCancelled {
            // Teardown drains this future; another start can retry recovery.
          }
        })().whenComplete(() {
          _recoveryInFlight = null;
        });
  }

  Future<void> _startSettingsSubscriptions() async {
    for (final subscription in _settingsSubscriptions) {
      await subscription.cancel();
    }
    _settingsSubscriptions
      ..clear()
      ..add(
        _appSettingsDao.watchDownloadsPaused().listen((paused) {
          if (paused != _paused) unawaited(_applyPaused(paused));
        }, onError: _onStreamError),
      )
      ..add(
        _appSettingsDao.watchMaxConcurrentDownloads().listen((value) {
          if (value == _maxConcurrent) return;
          _maxConcurrent = value;
          // Lowering the limit lets running transfers finish; it only stops
          // new ones from starting.
          unawaited(_processNext());
        }, onError: _onStreamError),
      );
  }

  /// Versions before 1.2.8 stored Android picker fallbacks as ordinary paths.
  /// Scoped storage never granted Navis reliable access to those paths. Disable
  /// the setting instead of touching user files; the settings UI will ask for a
  /// new persisted tree grant on the next selection. Like leaving any custom
  /// folder, Navis forgets the downloads in it and leaves the files there.
  Future<void> _migrateUnsafeAndroidCustomFolder() async {
    final path = _readCustomDownloadFolderPath()?.trim();
    if (!_isAndroid ||
        !_readCustomDownloadFolderEnabled() ||
        path == null ||
        path.isEmpty ||
        _isSafRoot(path)) {
      return;
    }
    // Forget reachable user files before changing the setting; unavailable
    // records remain intact under the same rule as an explicit disable.
    final leftInUserFolder = await _songIdsLeftInUserFolder();
    final forgottenSongIds = await _reachableDownloadsLeftInUserFolder(
      leftInUserFolder,
    );
    await _cacheDao.deleteCachedTracksBySongIds(forgottenSongIds);
    await _revokeReplaceConfirmations();
    await _appSettingsDao.updateCustomDownloadFolderEnabled(enabled: false);
    await _appSettingsDao.updateCustomDownloadFolderPath(null);
    await _appSettingsDao.updateCustomDownloadFolderStorageKind('filesystem');
    AppLogger.info(
      'Disabled legacy Android custom download folder without modifying files '
      '(downloads forgotten: ${forgottenSongIds.length}); '
      'a persisted SAF folder must be selected again.',
    );
  }

  /// Stop the service and cancel any active download.
  Future<void> stop() async {
    await stopAndWait();
  }

  /// Stops queue observation and drains transfers and startup recovery.
  ///
  /// Invalidates recovery before waiting so storage work cannot register an
  /// old session after teardown. Transfer cancellation cleanup also finishes
  /// before this returns.
  Future<void> stopAndWait() async {
    _stopped = true;
    _unwatchRepair();
    _lifecycleGeneration++;
    _folderCheckGeneration++;
    _folderRecheckTimer?.cancel();
    _folderRecheckTimer = null;
    // Also completes hold waiters so background backfills can drain.
    _releasePlaybackHold();
    await _queueSubscription?.cancel();
    _queueSubscription = null;
    for (final subscription in _settingsSubscriptions) {
      await subscription.cancel();
    }
    _settingsSubscriptions.clear();
    _retryTimer?.cancel();
    _retryTimer = null;
    _lyricsResumeTimer?.cancel();
    _lyricsResumeTimer = null;
    _lyricsCancelToken.cancel('Downloads stopped');
    _cancelTransfers(_CancelReason.requeue);
    await _startInFlight;
    await _recoveryInFlight;
    await _waitForCurrentWorkToStop();
    await _waitForBackgroundTasks();
    await _waitForPendingProgressWrites();
    if (_ownsProgressNotification) {
      await DownloadNotifier.dismissProgress().catchError((_) {});
    }
  }

  void _trackBackgroundTask(Future<void> task) {
    final tracked = task.catchError((Object error, StackTrace _) {
      AppLogger.warning(
        'Download background task failed: ${error.runtimeType}.',
      );
    });
    _backgroundTasks.add(tracked);
    unawaited(tracked.whenComplete(() => _backgroundTasks.remove(tracked)));
  }

  void _trackProgressWrite(Future<void> write) {
    final tracked = write.catchError((Object error, StackTrace _) {
      AppLogger.warning(
        'Download progress persistence failed: ${error.runtimeType}.',
      );
    });
    _pendingProgressWrites.add(tracked);
    unawaited(
      tracked.whenComplete(() => _pendingProgressWrites.remove(tracked)),
    );
  }

  Future<void> _waitForBackgroundTasks() async {
    while (_backgroundTasks.isNotEmpty) {
      await Future.wait<void>(_backgroundTasks.toList(growable: false));
    }
  }

  Future<void> _waitForPendingProgressWrites() async {
    while (_pendingProgressWrites.isNotEmpty) {
      await Future.wait<void>(_pendingProgressWrites.toList(growable: false));
    }
  }

  Future<void> configureCustomDownloadFolder({
    required bool enabled,
    String? path,
  }) async {
    final normalizedPath = path?.trim();
    if (enabled && (normalizedPath == null || normalizedPath.isEmpty)) {
      throw FileSystemException(
        'A custom download folder path is required when enabling the feature.',
      );
    }
    if (enabled) _checkCustomFolderAllowed(normalizedPath!);

    if (normalizedPath case final safPath? when _isSafRoot(safPath)) {
      await _runWithQueuePaused(() async {
        await _revokeReplaceConfirmations();
        await _safStorage.persistTree(safPath);
        final tree = await _safStorage.validateWritableTree(safPath);
        if (!tree.canRead || !tree.canWrite || !tree.canReplace) {
          throw const FileSystemException(
            'This Android folder cannot safely store Navis downloads.',
          );
        }
        final leftInUserFolder = await _songIdsLeftInUserFolder(
          targetSafTree: safPath,
        );
        final forgottenSongIds = await _reachableDownloadsLeftInUserFolder(
          leftInUserFolder,
        );
        await _relocatePermanentDownloadsToSaf(
          safPath,
          leaveSongIds: leftInUserFolder,
        );
        await _cacheDao.deleteCachedTracksBySongIds(forgottenSongIds);
        await _appSettingsDao.transaction(() async {
          await _appSettingsDao.updateCustomDownloadFolderPath(safPath);
          await _appSettingsDao.updateCustomDownloadFolderStorageKind(
            'androidSaf',
          );
          await _appSettingsDao.updateCustomDownloadFolderEnabled(
            enabled: enabled,
          );
        });
        _setFolderProblem(null);
        _endReturnCheck();
      });
      return;
    }
    await _runWithQueuePaused(() async {
      await _revokeReplaceConfirmations();
      final targetDirectory = await _permanentDirectory(
        customDownloadFolderEnabled: enabled,
        customDownloadFolderPath: enabled ? normalizedPath : null,
      );
      if (enabled) await _refuseBareMountPoint(targetDirectory);
      final leftInUserFolder = await _songIdsLeftInUserFolder(
        targetDirectory: enabled ? targetDirectory.path : null,
      );
      final forgottenSongIds = await _reachableDownloadsLeftInUserFolder(
        leftInUserFolder,
      );
      await _relocatePermanentDownloads(
        targetDirectory: targetDirectory,
        customDownloadFolderEnabled: enabled,
        customDownloadFolderPath: enabled ? normalizedPath : null,
        rollbackOnFailure: true,
        keepEntriesInsideTarget: enabled,
        // Files of an earlier user folder stay there.
        keepEntriesOutsideAppStorage: true,
        leaveSongIds: leftInUserFolder,
      );
      // Reachable user files are forgotten before switching. Unreachable
      // records remain intact and app-storage startup leaves them alone.
      await _cacheDao.deleteCachedTracksBySongIds(forgottenSongIds);
      await _appSettingsDao.transaction(() async {
        await _appSettingsDao.updateCustomDownloadFolderPath(
          enabled ? normalizedPath : null,
        );
        await _appSettingsDao.updateCustomDownloadFolderStorageKind(
          'filesystem',
        );
        await _appSettingsDao.updateCustomDownloadFolderEnabled(
          enabled: enabled,
        );
      });
      _setFolderProblem(null);
      _endReturnCheck();
    });
  }

  Future<PermanentDownloadImportPreview> previewCustomDownloadFolder(
    String path,
  ) async {
    _checkCustomFolderAllowed(path.trim());
    final folder = Directory(path);
    if (!_isSafRoot(path)) await _refuseBareMountPoint(folder);
    return await _permanentDownloadImportService.preview(folder);
  }

  /// A clone diagnostics build reads a folder outside its run as unset, so
  /// choosing one would scan and adopt the user's files and then show the
  /// folder as off (issue #45). Refuse it before any work instead.
  void _checkCustomFolderAllowed(String path) {
    if (_rejectsCustomFolder(path)) {
      throw FileSystemException(
        'A diagnostics clone can only use a download folder inside its run '
        'folder.',
        path,
      );
    }
  }

  Future<PermanentDownloadImportResult> importCustomDownloadFolder(
    PermanentDownloadImportPreview preview, {
    Map<String, String> manualSongIds = const <String, String>{},
    bool includeRecognized = true,
  }) {
    return _runWithQueuePaused(() {
      // The import can be about to give a replaced file to another song.
      _replacedInQueue.removeWhere((_, old) => old.confirmed);
      return _permanentDownloadImportService.commit(
        preview,
        manualSongIds: manualSongIds,
        includeRecognized: includeRecognized,
      );
    });
  }

  Future<String> resolveActivePermanentDownloadPath() async {
    final selected = _readCustomDownloadFolderPath();
    if (_isSafRoot(selected)) return selected!;
    final directory = await _permanentDirectory();
    return directory.path;
  }

  /// Which downloads of [songIds] may be the person's own files, by song id
  /// with the file's path. Ask before deleting or replacing one, and hand this
  /// map back as `confirmed`.
  Future<Map<String, String>> ownDownloads(Iterable<String> songIds) async {
    final own = <String, String>{};
    final mayBeOwn = _ownershipCheck();
    for (final songId in songIds) {
      final track = await _cacheDao.getCachedTrack(songId);
      if (track?.cacheType == CacheType.permanent &&
          await mayBeOwn(track!.filePath)) {
        own[songId] = track.filePath;
      }
    }
    return own;
  }

  /// Whether the download at [path] may be a file of the person's own: every
  /// one on iOS (Files shows the app folder), elsewhere one outside app storage
  /// or inside the chosen folder. Any doubt is a yes.
  Future<bool> _mayBeOwn(String path) => _ownershipCheck()(path);

  /// [_mayBeOwn] for the downloads of one action: the chosen folder is resolved
  /// once, and after one look that timed out the rest are a yes without looking,
  /// so a folder that hangs is waited for only once.
  Future<bool> Function(String path) _ownershipCheck() {
    Future<DownloadRootIdentity?>? chosen;
    var gaveUp = false;
    return (path) async {
      if (_isIOS || gaveUp) return true;
      try {
        return await _liesInPersonsReach(
          path,
          () => chosen ??= _chosenFolderIdentity(),
        ).timeout(const Duration(seconds: 5));
      } on TimeoutException {
        gaveUp = true;
        return true;
      } on Object {
        return true;
      }
    };
  }

  /// The chosen folder in the filesystem, or null when there is none.
  Future<DownloadRootIdentity?> _chosenFolderIdentity() async {
    final chosen = _readCustomDownloadFolderEnabled()
        ? _readCustomDownloadFolderPath()?.trim()
        : null;
    if (chosen == null || chosen.isEmpty || _isSafRoot(chosen)) return null;
    String? canonical;
    try {
      canonical = await Directory(chosen).resolveSymbolicLinks();
    } on PathNotFoundException {
      // A folder that is away is compared as written.
    }
    return DownloadRootIdentity.of(chosen, canonicalRoot: canonical);
  }

  Future<bool> _liesInPersonsReach(
    String path,
    Future<DownloadRootIdentity?> Function() chosenFolder,
  ) async {
    // Lexical, so a user's drive that is slow or away is never touched.
    if (!await mayForgetMissingDownload(
      path,
      readSupportDirectory: _readSupportDirectory,
      isIOS: false,
    )) {
      return true;
    }
    // A link inside app storage can lead into a folder of the person's.
    final file = File(path);
    // Keep storage latency off the UI isolate.
    // ignore: avoid_slow_async_io
    final real = await file.exists() ? await file.resolveSymbolicLinks() : path;
    if ((await _appAudioIdentity()).keyFor(real) == null) return true;
    final folder = await chosenFolder();
    return folder != null &&
        (folder.keyFor(path) != null || folder.keyFor(real) != null);
  }

  /// Takes back every agreement to replace a file: it was for the file where it
  /// was when asked.
  Future<void> _revokeReplaceConfirmations() async {
    _replacedInQueue.removeWhere((_, old) => old.confirmed);
    await _downloadQueueDao.capPriority(replacesDownloadPriority);
  }

  /// Removes the downloads of [songIds]. A download in the active folder while
  /// that is away stays, because its file cannot be deleted; the others are
  /// still removed before that error is thrown.
  ///
  /// A file that may be the person's own ([ownDownloads]) stays a download
  /// unless [confirmed] names it with this path. Returns how many stayed.
  Future<int> removeDownloadedTracks(
    Iterable<String> songIds, {
    Map<String, String> confirmed = const <String, String>{},
  }) async {
    var kept = 0;
    var removedPermanent = false;
    FileSystemException? failure;
    bool? folderThere;
    final mayBeOwn = _ownershipCheck();
    for (final songId in songIds) {
      final track = await _cacheDao.getCachedTrack(songId);
      if (track == null || track.cacheType != CacheType.permanent) {
        await _cacheDao.removeCachedTrack(songId);
        continue;
      }
      if (confirmed[songId] != track.filePath &&
          await mayBeOwn(track.filePath)) {
        kept++;
        continue;
      }
      // A waiting quality change would bring the removed download back.
      final pending = await _downloadQueueDao.findBySongId(songId);
      if (pending != null) await cancelQueueItem(pending.id);
      try {
        if (await _downloadExists(track.filePath)) {
          await _deletePermanentLocator(track.filePath);
          // The delete is best effort: a file still there stays a download.
          if (await _downloadExists(track.filePath)) {
            throw FileSystemException('Delete failed', track.filePath);
          }
        } else if (!(folderThere ??=
            await _checkDownloadFolder() ||
            _folderProblem == DownloadFolderProblem.noSpace)) {
          throw DownloadFolderUnavailableException(
            _folderProblem ?? DownloadFolderProblem.missing,
          );
        }
      } on FileSystemException catch (error) {
        failure ??= error;
        continue;
      }
      await _cacheDao.removeCachedTrack(songId);
      // A song the server no longer has existed only for this download,
      // unless the user liked, rated, played or listed it.
      await _libraryDao.deleteLocalOnlySong(songId);
      removedPermanent = true;
    }
    if (removedPermanent) await pruneDownloadArtwork();
    if (failure != null) throw failure;
    return kept;
  }

  /// The durable cover art of permanent downloads.
  PermanentArtworkStore get artworkStore => _artworkStore;

  /// Whether a database repair is waiting to re-adopt downloads
  /// (`<db>.readopt`). The fresh database does not know the files on disk, so
  /// nothing may delete them or their artwork until re-adoption has run. An
  /// unreadable location counts as pending: never delete on a doubt.
  Future<bool> _readoptPending() async {
    final read = _readDatabaseFile;
    if (read == null) return false;
    try {
      final file = await read();
      return file != null && readoptMarkerExists(file);
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Repair marker unreadable: ${error.runtimeType}',
      );
      return true;
    }
  }

  /// Final paths of downloads whose finish step is journaled but not done.
  Future<Set<String>> _pendingFinishPaths() async => <String>{
    for (final item in await _downloadQueueDao.watchQueue().first)
      if (item.finishJournal case final journal?)
        (jsonDecode(journal) as Map<String, dynamic>)['path'] as String,
  };

  Future<void>? _readoptInFlight;

  /// After a database repair, brings the files under the default download
  /// folder back: files the new catalog identifies are adopted; every other
  /// file is registered in place as a "Not on your server" download (the
  /// retained-download shape), so nothing is deleted and everything plays.
  /// `<db>.readopt` is deleted only when every listed file is known by path and
  /// none was inaccessible.
  ///
  /// [registerUnmatched] must be false unless the catalog sync that triggered
  /// this was complete: on a partial catalog a file might still match, and
  /// registering it first would leave a duplicate. Never throws; the marker
  /// stays and the next trigger retries.
  Future<void> readoptAfterRepair({required bool registerUnmatched}) =>
      _readoptInFlight ??= _readopt(registerUnmatched: registerUnmatched)
          .whenComplete(() => _readoptInFlight = null);

  /// The start trigger: re-adopts once the persisted evidence says the active
  /// server's first full catalog finished (the same evidence as
  /// `hasCompletedInitialCatalog`; kept inline because that lives in the
  /// presentation layer, which imports this file). Without it nothing happens.
  Future<void> _readoptWhenCatalogReady() async {
    try {
      if (await _readoptMarker() == null) return;
      final database = _cacheDao.attachedDatabase;
      final server = await database.serverDao.getActiveServer();
      final id = server?.id;
      if (id == null) return;
      final state = await database.librarySyncDao.getOrCreateState(id);
      if (server!.lastSynced == null && state.lastCatalogSyncedAt == null) {
        return;
      }
      await readoptAfterRepair(registerUnmatched: true);
    } on Object catch (error) {
      AppLogger.warning('DownloadService: Re-adoption skipped: $error');
    }
  }

  Future<File?> _readoptMarker() async {
    final read = _readDatabaseFile;
    if (read == null) return null;
    try {
      final file = await read();
      final marker = file == null ? null : readoptMarkerFile(file);
      return marker != null && marker.existsSync() ? marker : null;
    } on Object {
      return null;
    }
  }

  Future<void> _readopt({required bool registerUnmatched}) async {
    try {
      final marker = await _readoptMarker();
      if (marker == null) return;
      final root = await _permanentPathResolver.resolveDefaultRoot();
      // Keep metadata access asynchronous so storage latency cannot stall UI.
      // ignore: avoid_slow_async_io
      if (!await root.exists()) {
        await marker.delete();
        return;
      }
      final import = _permanentDownloadImportService;
      final preview = await import.preview(root, trustOwnFolder: true);
      // Only audio: the root can hold the user's own files (iOS shows it in
      // Files), and a file that is never registered must not hold re-adoption
      // open either. A file Navis identified by its manifest or embedded
      // identity is its own whatever its suffix; a name match must still pass
      // the audio check (a song without a suffix can name-match Cover.jpg). An
      // unreadable entry keeps the marker because it cannot be checked.
      final items = [
        for (final item in preview.items)
          if (item.disposition ==
                  PermanentDownloadImportDisposition.inaccessible ||
              (item.disposition ==
                      PermanentDownloadImportDisposition.recognized &&
                  (item.matchOrigin == PermanentDownloadMatchOrigin.manifest ||
                      item.matchOrigin ==
                          PermanentDownloadMatchOrigin.embeddedIdentity)) ||
              _audioExtensions.contains(item.format.toLowerCase()))
            item,
      ];
      final identity = await DownloadRootIdentity.resolve(root.path);

      // Identity matches, one file per song: cache rows are keyed by song id,
      // so a second file for the same song would orphan the first. A name-only
      // match is not trusted; that file is registered below instead.
      final winners = <String, PermanentDownloadImportItem>{};
      for (final item in items) {
        final songId = item.songId;
        if (songId == null ||
            item.disposition != PermanentDownloadImportDisposition.recognized ||
            item.matchOrigin == PermanentDownloadMatchOrigin.filenameOnly) {
          continue;
        }
        final best = winners[songId];
        if (best == null ||
            (best.matchOrigin == PermanentDownloadMatchOrigin.filenameArtist &&
                item.matchOrigin !=
                    PermanentDownloadMatchOrigin.filenameArtist)) {
          winners[songId] = item;
        }
      }
      if (winners.isNotEmpty) {
        await import.commit(
          PermanentDownloadImportPreview(
            rootPath: preview.rootPath,
            items: winners.values.toList(),
          ),
        );
      }

      // Path-keyed from here on, never by disposition: an item may be
      // "already registered" by song id while its own file has no row.
      Future<Set<String>> knownKeys() async => <String>{
        for (final path in [
          ...(await _cacheDao.getPermanentEntries()).map((e) => e.filePath),
          ...await _pendingFinishPaths(),
        ])
          if (identity.keyFor(path) case final key?) identity.lookupKey(key),
      };
      var known = await knownKeys();
      if (registerUnmatched) {
        for (final item in items) {
          if (item.disposition ==
                  PermanentDownloadImportDisposition.inaccessible ||
              item.disposition ==
                  PermanentDownloadImportDisposition.profileMismatch ||
              known.contains(identity.lookupKey(item.relativePath))) {
            continue;
          }
          await _registerUnmatchedDownload(item, identity);
        }
        known = await knownKeys();
      }
      final done = items.every(
        (item) =>
            item.disposition !=
                PermanentDownloadImportDisposition.inaccessible &&
            known.contains(identity.lookupKey(item.relativePath)),
      );
      if (done) await marker.delete();
    } on Object catch (error) {
      AppLogger.warning('DownloadService: Re-adoption will retry: $error');
    }
  }

  /// Registers one unmatched file in place with what Navis can read from it:
  /// FLAC comments, else the file name (a trailing ` [hash]` is the path
  /// resolver's collision suffix) and the folder as artist. No duration or
  /// artwork.
  Future<void> _registerUnmatchedDownload(
    PermanentDownloadImportItem item,
    DownloadRootIdentity identity,
  ) {
    String? tag(String key) {
      final value = item.tags[key]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    int? number(String key) => int.tryParse(tag(key)?.split('/').first ?? '');
    final segments = p.posix.split(item.relativePath);
    final stem = p.posix.basenameWithoutExtension(item.relativePath);
    final nameTitle = stem.replaceFirst(
      RegExp(r'\s\[[0-9a-f]{8}(?:-\d+)?\]$'),
      '',
    );
    return _libraryDao.registerUnmatchedDownload(
      identityHint: item.identityHint,
      fallbackId:
          'local-file-${sha256.convert(utf8.encode(item.relativePath)).toString().substring(0, 16)}',
      title: tag('TITLE') ?? (nameTitle.isEmpty ? stem : nameTitle),
      artistName:
          tag('ARTIST') ??
          (segments.length > 1 ? segments[segments.length - 2] : null),
      albumName: tag('ALBUM'),
      track: number('TRACKNUMBER'),
      discNumber: number('DISCNUMBER'),
      recordingMbid: tag('MUSICBRAINZ_TRACKID'),
      suffix: item.format,
      contentType: audioMimeTypeFor(item.format),
      filePath: identity.pathFor(item.relativePath),
      fileSize: item.fileSize,
      format: item.format,
    );
  }

  /// The one place download artwork is pruned, behind the readopt gate.
  Future<void> _pruneArtwork(Set<String> referenced) async {
    if (await _readoptPending()) return;
    await _artworkStore.prune(referenced);
  }

  /// Deletes stored cover art no permanent download uses any more.
  Future<void> pruneDownloadArtwork() async {
    try {
      final referenced = await _downloadCoverArtIds();
      if (referenced != null) await _pruneArtwork(referenced);
    } on Object catch (error) {
      AppLogger.warning('DownloadService: Artwork prune failed: $error');
    }
  }

  /// The cover art ids of permanent downloads, or null when some download's
  /// song is not in the library (during a library rebuild, for example): a
  /// partial view must never delete a cover a download may still use.
  Future<Set<String>?> _downloadCoverArtIds() async {
    final songIds = await _cacheDao.getPermanentlyCachedSongIds();
    if (songIds.isEmpty) return const <String>{};
    final songs = await _libraryDao.getSongsByIds(songIds);
    if (songs.length < songIds.length) return null;
    return <String>{
      for (final song in songs)
        if (song.coverArt?.trim() case final id? when id.isNotEmpty) id,
    };
  }

  // ---------------------------------------------------------------------------
  // Queue control
  // ---------------------------------------------------------------------------

  /// Whether the queue is paused.
  bool get isPaused => _paused;

  /// The configured number of concurrent downloads.
  int get maxConcurrentDownloads => _maxConcurrent;

  /// Queue ids with a transfer or finish in progress.
  Set<int> get activeQueueIds => Set<int>.unmodifiable(_workers.keys);

  /// The most downloads that ran at once since the last
  /// [resetPeakActiveDownloads], for diagnostics.
  int get peakActiveDownloads => _peakActiveDownloads;
  int _peakActiveDownloads = 0;

  void resetPeakActiveDownloads() => _peakActiveDownloads = _workers.length;

  /// How many downloads may run right now: none while paused or held by the
  /// Wi-Fi-only setting, one on cellular or after a server refusal, otherwise
  /// the user's setting.
  int get effectiveConcurrency {
    if (_paused || _folderProblem != null || !_readIsOnline()) return 0;
    final onWifi = _readIsWifi();
    if (_readWifiOnly() && !onWifi) return 0;
    return onWifi && _refusals == 0 ? _maxConcurrent : 1;
  }

  /// Pauses or resumes the whole queue. Pausing returns transfers in flight
  /// to the queue; their part files are discarded.
  Future<void> setPaused({required bool paused}) async {
    await _appSettingsDao.updateDownloadsPaused(paused: paused);
    await _applyPaused(paused);
  }

  Future<void> _applyPaused(bool paused) async {
    _paused = paused;
    _pausedUnread = false;
    if (paused) {
      _cancelTransfers(_CancelReason.requeue);
      await DownloadNotifier.dismissProgress().catchError((_) {});
    } else {
      await refreshDownloadFolder();
    }
  }

  /// Saves the number of concurrent downloads and starts more if allowed.
  Future<void> setMaxConcurrentDownloads(int value) async {
    _maxConcurrent = sanitizeConcurrentDownloads(value);
    _concurrencyUnread = false;
    await _appSettingsDao.updateMaxConcurrentDownloads(_maxConcurrent);
    await _processNext();
  }

  /// Removes one queue item, stopping its transfer if one is in flight. The
  /// partial file is deleted and nothing is registered.
  Future<void> cancelQueueItem(int id) async {
    _retryNotBefore.remove(id);
    if (_workers.containsKey(id)) {
      _cancelReasons[id] = _CancelReason.remove;
      _activeTransfers[id]?.cancel('Download cancelled');
    }
    await _downloadQueueDao.remove(id);
  }

  /// Removes every queue item, stopping transfers in flight.
  Future<void> clearQueue() async {
    _retryNotBefore.clear();
    _cancelTransfers(_CancelReason.remove);
    await _downloadQueueDao.clearQueue();
  }

  /// Cancels every claimed item. Items without a transfer yet see the reason
  /// before they start one.
  void _cancelTransfers(_CancelReason reason) {
    for (final id in _workers.keys) {
      _cancelReasons[id] = reason;
      _activeTransfers[id]?.cancel(reason.name);
    }
  }

  Future<void> _startQueueSubscription() async {
    await _queueSubscription?.cancel();
    _queueSubscription = _downloadQueueDao.watchQueue().listen(
      (_) => unawaited(_processNext()),
      onError: _onStreamError,
    );
    unawaited(_processNext());
  }

  /// Trigger queue processing after external conditions change, and complete
  /// once no download is running: the queue is empty, held (paused, Wi-Fi
  /// only), or waiting out a retry backoff. Also re-arms a startup lyrics or
  /// artwork backfill pass that was blocked by a missing API client, the
  /// network policy, or an LRCLIB cooldown. Completed gates reopen only when
  /// a local metadata check finds missing synced lyrics or artwork.
  ///
  /// The internal processing and Wi-Fi guards remain authoritative, so callers
  /// can invoke this optimistically when settings or connectivity change.
  Future<void> processQueuedDownloads() async {
    if (_standDown()) return;
    _pumpBackfills(rearm: true);
    if (await _checkDownloadFolder()) await _recoverStartup();
    await _processNext();
    await _waitForIdle();
  }

  /// Whether a background backfill may use the network now — the transfers'
  /// rule: any connection, unless the user restricted downloads to Wi-Fi.
  bool _backfillNetworkAllowed() =>
      !_stopped && _readIsOnline() && (!_readWifiOnly() || _readIsWifi());

  final _BackfillGate _lyricsBackfillGate = _BackfillGate();
  final _BackfillGate _artworkBackfillGate = _BackfillGate();

  final _backfillChanges = StreamController<BackfillProgress>.broadcast();
  BackfillProgress _backfillProgress = const BackfillProgress();
  Future<void>? _automaticBackfillRun;
  Future<void>? _manualBackfillRun;
  Timer? _lyricsResumeTimer;
  CancelToken _lyricsCancelToken = CancelToken();
  bool _lyricsResumePending = false;
  bool _forceLyricsBackfill = false;
  bool? _lastLyricsAllowed;
  bool _lyricsBackoffResetPending = false;
  final _visitedLyrics = <String>{};

  /// The latest snapshot, including final counts while idle.
  BackfillProgress get currentBackfillProgress => _backfillProgress;

  /// Broadcast snapshots, with the current value seeded after subscribing.
  Stream<BackfillProgress> get backfillProgress => Stream.multi((sink) {
    final subscription = _backfillChanges.stream.listen(
      sink.add,
      onDone: sink.close,
    );
    sink.add(currentBackfillProgress);
    sink.onCancel = subscription.cancel;
  }, isBroadcast: true);

  void _emitBackfill({
    BackfillPhase? phase,
    int? done,
    int? total,
    BackfillBlockedReason? blockedReason,
    BackfillResult? lastResult,
  }) {
    _backfillProgress = BackfillProgress(
      phase: phase ?? _backfillProgress.phase,
      done: done ?? _backfillProgress.done,
      total: total ?? _backfillProgress.total,
      blockedReason: blockedReason ?? _backfillProgress.blockedReason,
      resumeAt:
          (blockedReason ?? _backfillProgress.blockedReason) ==
              BackfillBlockedReason.rateLimited
          ? _lrclibClient.retryAt
          : null,
      lastResult: lastResult ?? _backfillProgress.lastResult,
    );
    if (!_backfillChanges.isClosed) _backfillChanges.add(_backfillProgress);
  }

  bool _backfillReady() {
    if (_stopped) return false;
    if (!_isConnected() || !_readIsOnline()) {
      _lyricsResumeTimer?.cancel();
      _lyricsResumeTimer = null;
      _emitBackfill(blockedReason: BackfillBlockedReason.offline);
      return false;
    }
    if (!_backfillNetworkAllowed()) {
      _lyricsResumeTimer?.cancel();
      _lyricsResumeTimer = null;
      _emitBackfill(blockedReason: BackfillBlockedReason.wifiOnly);
      return false;
    }
    return true;
  }

  /// Runs a fresh lyrics and artwork pass, sharing concurrent manual calls.
  ///
  /// Automatic work drains first; force bypasses only the lyrics miss backoff.
  Future<void> runBackfillNow() {
    if (_manualBackfillRun case final run?) return run;
    final run = _manualBackfillRun =
        () async {
          await _automaticBackfillRun;
          _forceLyricsBackfill = true;
          await _runBackfillPasses(force: true);
        }().whenComplete(() {
          _manualBackfillRun = null;
          _repumpForNewOwners();
          if (_lyricsBackoffResetPending) _pumpBackfills();
        });
    _trackBackgroundTask(run);
    return run;
  }

  /// One automatic lyrics and artwork pass for the Android background worker,
  /// which never calls [start]: no queue, no folder recovery. Respects the
  /// lyrics miss backoff (unlike [runBackfillNow]); end it with [stopAndWait].
  Future<void> runBackgroundBackfill() {
    final run = _runAutomaticBackfillPasses(rearm: true);
    _trackBackgroundTask(run);
    return run;
  }

  /// A blocked automatic pass re-arms from the existing queue pump.
  void _pumpBackfills({bool rearm = false}) {
    if (_stopped) return;
    _refreshLyricsRequestPolicy();
    final allowed = _readLyricsAllowed();
    if (_lastLyricsAllowed != null && _lastLyricsAllowed != allowed) {
      _lyricsBackfillGate.done = false;
    }
    if (_lastLyricsAllowed == false && allowed) {
      _lyricsBackoffResetPending = true;
    }
    _lastLyricsAllowed = allowed;
    if (!allowed) {
      _lyricsResumeTimer?.cancel();
      _lyricsResumeTimer = null;
      _lyricsResumePending = false;
      if (_backfillProgress.blockedReason ==
          BackfillBlockedReason.rateLimited) {
        _emitBackfill(blockedReason: BackfillBlockedReason.none);
      }
    }
    if (!_backfillReady() && !_lyricsBackoffResetPending) return;
    if (_manualBackfillRun != null ||
        _automaticBackfillRun != null ||
        (!rearm &&
            !_lyricsBackoffResetPending &&
            _lyricsBackfillGate.done &&
            _artworkBackfillGate.done)) {
      return;
    }
    if (!_lyricsBackoffResetPending &&
        _lyricsResumePending &&
        _lrclibClient.isRateLimited) {
      _emitBackfill(blockedReason: BackfillBlockedReason.rateLimited);
      _armLyricsResume();
      return;
    }
    final run = _automaticBackfillRun =
        _runAutomaticBackfillPasses(rearm: rearm).whenComplete(() {
          _automaticBackfillRun = null;
          _repumpForNewOwners();
          if (_lyricsBackoffResetPending) _pumpBackfills();
        });
    _trackBackgroundTask(run);
  }

  /// [id]'s owner. Without one the id is noted, so that the server connecting
  /// during a pass gets another.
  SubsonicApiClient? _ownerOf(String id) {
    final source = _sourceFor(id);
    if (source == null) _skippedUnowned.add(id);
    return source;
  }

  /// An owner that connected while a pass ran asked for another pass in vain,
  /// and the pass then closed its gate: run it again.
  void _repumpForNewOwners() {
    if (_stopped) return;
    final connected = _skippedUnowned.any((id) => _sourceFor(id) != null);
    _skippedUnowned.clear();
    if (connected) _pumpBackfills(rearm: true);
  }

  Future<void> _runAutomaticBackfillPasses({required bool rearm}) async {
    if (_lyricsBackoffResetPending) {
      _lyricsBackoffResetPending = false;
      // Drain any active pass first, then persist the reset even while offline.
      await _libraryDao.clearEmptyLyricsFailureBackoff();
      _lyricsBackfillGate.done = false;
    }
    if (!_backfillReady()) return;
    // Reuse verified covers; the store invalidates presence on writes/pruning.
    final songs = await _cacheDao.getPermanentDownloadMetadata();
    if (rearm) {
      _lyricsBackfillGate.done = false;
      _artworkBackfillGate.done = false;
    }
    // A server gone during the read must not look like nothing left to do.
    if (!_backfillReady()) return;
    if (!songs.any(
      (song) =>
          _shouldBackfillLyrics(
            song.lyricsCache,
            force: _forceLyricsBackfill,
          ) &&
          _ownerOf(song.songId) != null,
    )) {
      _lyricsBackfillGate.done = true;
      _lyricsResumePending = false;
      _visitedLyrics.clear();
      _forceLyricsBackfill = false;
    }
    if (!_artworkBackfillGate.done) {
      final covers = songs
          .map((song) => song.coverArt?.trim())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      var complete = true;
      for (final id in covers) {
        if (await _artworkStore.verifyPresent(id)) continue;
        if (!_backfillReady()) return;
        if (_ownerOf(id) != null) {
          complete = false;
          break;
        }
      }
      _artworkBackfillGate.done = complete;
    }
    if (!_backfillReady()) return;
    if (_lyricsBackfillGate.done && _artworkBackfillGate.done) {
      _emitBackfill(blockedReason: BackfillBlockedReason.none);
      return;
    }
    await _runBackfillPasses(force: false);
  }

  Future<void> _runBackfillPasses({required bool force}) async {
    _refreshLyricsRequestPolicy();
    _emitBackfill(
      done: 0,
      total: 0,
      blockedReason: _lrclibClient.isRateLimited || _lyricsResumePending
          ? BackfillBlockedReason.rateLimited
          : BackfillBlockedReason.none,
      lastResult: _lyricsResumePending
          ? _backfillProgress.lastResult
          : (lyricsResolved: 0, artworkStored: 0),
    );
    try {
      await _pumpBackfill(
        _lyricsBackfillGate,
        () => _backfillLyricsForDownloadedSongs(force: _forceLyricsBackfill),
        force: force,
      );
      if (!_stopped) {
        await _pumpBackfill(
          _artworkBackfillGate,
          _backfillArtworkForDownloadedSongs,
          force: force,
        );
      }
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: backfill failed: ${error.runtimeType}',
      );
    } finally {
      if (!_lyricsResumePending &&
          _backfillProgress.blockedReason ==
              BackfillBlockedReason.rateLimited) {
        _emitBackfill(blockedReason: BackfillBlockedReason.none);
      }
      _emitBackfill(phase: BackfillPhase.idle);
      _armLyricsResume();
    }
  }

  void _refreshLyricsRequestPolicy() {
    if (_stopped ||
        !_readLyricsAllowed() ||
        !_backfillNetworkAllowed() ||
        !_isConnected()) {
      _lyricsCancelToken.cancel('Background lyrics blocked');
    } else if (_lyricsCancelToken.isCancelled) {
      _lyricsCancelToken = CancelToken();
    }
  }

  void _armLyricsResume() {
    _lyricsResumeTimer?.cancel();
    _lyricsResumeTimer = null;
    if (!_lyricsResumePending ||
        _stopped ||
        !_readLyricsAllowed() ||
        _lrclibClient.retryAt == null ||
        !_backfillReady()) {
      return;
    }
    // Arm after artwork finishes so a cooldown expiring during artwork is
    // consumed by the same single-flight pump, including an immediate wake-up.
    _lyricsResumeTimer = Timer(_lrclibClient.cooldownRemaining, () {
      _lyricsResumeTimer = null;
      _pumpBackfills();
    });
  }

  bool _pauseLyricsForCooldown() {
    if (!_readLyricsAllowed() || !_lrclibClient.isRateLimited) return false;
    _lyricsResumePending = true;
    _emitBackfill(blockedReason: BackfillBlockedReason.rateLimited);
    return true;
  }

  Future<void> _pumpBackfill(
    _BackfillGate gate,
    Future<bool> Function() pass, {
    required bool force,
  }) async {
    await gate.inFlight;
    if (gate.done && !force) return;
    gate.inFlight = pass()
        .then((completed) {
          gate.done = completed;
        })
        .whenComplete(() {
          gate.inFlight = null;
        });
    await gate.inFlight;
  }

  Future<void> _waitForIdle() async {
    while (true) {
      if (_workers.isNotEmpty) {
        await Future.wait<void>(_workers.values.toList(growable: false));
      } else if (_pumping) {
        await Future<void>.delayed(Duration.zero);
      } else {
        return;
      }
    }
  }

  Future<T> _runWithQueuePaused<T>(Future<T> Function() action) async {
    if (_maintenanceInProgress) {
      throw StateError('Download maintenance is already in progress.');
    }
    _maintenanceInProgress = true;
    final hadSubscription = _queueSubscription != null;
    await _queueSubscription?.cancel();
    _queueSubscription = null;
    _cancelTransfers(_CancelReason.requeue);
    await _waitForCurrentWorkToStop();
    try {
      return await action();
    } finally {
      _maintenanceInProgress = false;
      if (hadSubscription && !_stopped) {
        await _startQueueSubscription();
      }
    }
  }

  Future<void> _waitForCurrentWorkToStop() async {
    while (_workers.isNotEmpty || _pumping) {
      if (_workers.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        continue;
      }
      await Future.wait<void>(_workers.values.toList(growable: false));
    }
    // A cached song being kept has no worker.
    if (_finalizeTail case final filing?) await filing;
  }

  // ---------------------------------------------------------------------------
  // Enqueue helpers
  // ---------------------------------------------------------------------------

  /// [ids] with every remote catalog copy replaced by its library song, which
  /// is what the server can download. A copy with no match keeps its id.
  Future<List<String>> _libraryIdsFor(List<String> ids) async {
    final remote = ids.where((id) => !isServerAddressableSongId(id)).toList();
    final resolve = _resolveLibraryIds;
    if (remote.isEmpty || resolve == null) return ids;
    try {
      final mapped = await resolve(remote);
      return [for (final id in ids) mapped[id] ?? id];
    } on Object catch (error) {
      // The ids as given still download (or fail on their own terms).
      AppLogger.warning('DownloadService: remote copy mapping skipped: $error');
      return ids;
    }
  }

  /// Enqueue a single song for permanent download.
  ///
  /// If the song is already in the rolling cache with a compatible quality,
  /// it is promoted to permanent storage instantly (no re-download needed).
  /// Skips if the song is already queued or downloading.
  /// When [forceRedownload] is true, re-downloads even if a permanent cache
  /// entry already exists and replaces it (see [changeDownloadQuality]).
  Future<void> enqueueSong(
    String songId, {
    String? albumId,
    String? playlistId,
    String? quality,
    String? format,
    bool forceRedownload = false,
    String? confirmedPath,
  }) async {
    songId = (await _libraryIdsFor([songId])).single;
    final folderUsable = await _checkRequestedFolder();
    final libraryRows = await _libraryDao.getSongsByIds(<String>[songId]);
    if (libraryRows.firstOrNull?.serverDeletedAt != null) {
      AppLogger.info(
        'DownloadService: Skipping local-only deleted song $songId.',
      );
      return;
    }
    // Dedup: skip if already queued or downloading.
    final existing = await _downloadQueueDao.findBySongId(songId);
    if (existing != null &&
        (existing.status == DownloadStatus.queued ||
            existing.status == DownloadStatus.downloading)) {
      return;
    }
    // Also skip if already permanently cached (unless force re-download).
    if (!forceRedownload) {
      final cached = await _cacheDao.getCachedTrack(songId);
      final song = libraryRows.firstOrNull;
      if (cached != null &&
          cached.cacheType == CacheType.permanent &&
          isCacheQualityCompatible(cached, quality, format, song: song) &&
          !(folderUsable && await _downloadGone(cached))) {
        return;
      }

      // Smart download: if the song is in rolling cache with a compatible
      // quality, promote it to permanent storage instead of re-downloading.
      if (folderUsable &&
          cached != null &&
          cached.cacheType == CacheType.rolling) {
        if (isCacheQualityCompatible(cached, quality, format, song: song)) {
          final promoted = await promoteToPermanent(songId);
          if (promoted) {
            AppLogger.info(
              'DownloadService: Promoted rolling-cached track $songId '
              'to permanent (saved bandwidth).',
            );
            return;
          }
        }
      }
    }
    AppLogger.info(
      'DownloadService: Enqueuing song $songId '
      '(albumId=$albumId, quality=$quality, format=$format).',
    );
    // Check again where nothing can interleave: a batch enqueue may have
    // queued this song since the dedup above.
    final queued = await _downloadQueueDao.transaction(() async {
      final current = await _downloadQueueDao.findBySongId(songId);
      if (current != null &&
          (current.status == DownloadStatus.queued ||
              current.status == DownloadStatus.downloading)) {
        return false;
      }
      // Remove any stale failed entry before re-enqueueing.
      if (current != null) await _downloadQueueDao.remove(current.id);
      await _downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: Value(songId),
          albumId: Value(albumId),
          playlistId: Value(playlistId),
          quality: Value(quality),
          format: Value(format),
          status: DownloadStatus.queued,
          addedAt: DateTime.now(),
          priority: Value(
            !forceRedownload
                ? 0
                : confirmedPath == null
                ? replacesDownloadPriority
                : _confirmedPriority(confirmedPath),
          ),
        ),
      );
      return true;
    });
    if (!queued) return;
    if (_folderProblem != null) await _recordQueueHold();
  }

  /// Replaces the download of [songId], stored as [from], with one in [to].
  /// The old file stays until the new one is registered, so a change made
  /// offline or one that fails loses nothing. An earlier change that is still
  /// waiting is dropped; picking [from] again queues nothing. Returns whether
  /// a download was queued, or null when nothing was touched because the file
  /// may be the person's own ([ownDownloads]) and [confirmed] does not name it.
  Future<bool?> changeDownloadQuality(
    String songId, {
    required DownloadQualityChoice from,
    required DownloadQualityChoice to,
    Map<String, String> confirmed = const <String, String>{},
  }) async {
    if (!to.sameQualityAs(from)) {
      final id = (await _libraryIdsFor([songId])).single;
      final track = await _cacheDao.getCachedTrack(id);
      if (track?.cacheType == CacheType.permanent &&
          confirmed[songId] != track!.filePath &&
          await _mayBeOwn(track.filePath)) {
        return null;
      }
    }
    final pending = await _downloadQueueDao.findBySongId(songId);
    if (pending != null) await cancelQueueItem(pending.id);
    if (to.sameQualityAs(from)) return false;
    await enqueueSong(
      songId,
      forceRedownload: true,
      confirmedPath: confirmed[songId],
      quality: to.quality,
      format: to.format,
    );
    return true;
  }

  /// Enqueue all songs for an album using batch operations.
  ///
  /// Returns the number of songs newly queued. This method uses batch DB
  /// queries + a single bulk insert to avoid the O(3n) round-trip overhead
  /// of the old per-song approach.
  Future<int> enqueueAlbum(
    String albumId, {
    String? quality,
    String? format,
    bool skipDownloaded = false,
  }) async {
    final songs = await _libraryDao.watchSongsByAlbum(albumId).first;
    if (songs.isEmpty) return 0;

    AppLogger.info(
      'DownloadService: Enqueuing album $albumId '
      '(${songs.length} songs, quality=$quality, format=$format).',
    );
    final songIds = songs.map((s) => s.id).toList();
    return await _batchEnqueue(
      songIds: songIds,
      albumId: albumId,
      quality: quality,
      format: format,
      skipDownloaded: skipDownloaded,
    );
  }

  /// Enqueue all songs for a playlist using batch operations.
  ///
  /// Returns the number of songs newly queued.
  Future<int> enqueuePlaylist(
    String playlistId,
    List<String> songIds, {
    String? quality,
    String? format,
  }) async {
    if (songIds.isEmpty) return 0;
    return await _batchEnqueue(
      songIds: songIds,
      playlistId: playlistId,
      quality: quality,
      format: format,
    );
  }

  /// Enqueue many songs (no album or playlist) in one batch, for example the
  /// liked songs. Same rules as [enqueueSong]. Returns the number newly queued.
  ///
  /// [skipDownloaded] (also on [enqueueAlbum]) leaves every downloaded song as
  /// it is, whatever its quality: an automatic download must not replace one.
  Future<int> enqueueSongs(
    List<String> songIds, {
    String? quality,
    String? format,
    bool skipDownloaded = false,
  }) async {
    if (songIds.isEmpty) return 0;
    return await _batchEnqueue(
      songIds: songIds,
      quality: quality,
      format: format,
      skipDownloaded: skipDownloaded,
    );
  }

  /// Core batch enqueue logic shared by [enqueueAlbum], [enqueuePlaylist] and
  /// [enqueueSongs].
  ///
  /// 1. Batch-fetch existing queue entries + cache entries (2 queries).
  /// 2. Filter out duplicates, local-only deleted songs, songs already
  ///    queued/downloading or permanently cached.
  /// 3. Attempt rolling→permanent promotion for compatible cached songs.
  /// 4. Replace stale failed rows and bulk-insert the rest.
  Future<int> _batchEnqueue({
    required List<String> songIds,
    String? albumId,
    String? playlistId,
    String? quality,
    String? format,
    bool skipDownloaded = false,
  }) async {
    final folderUsable = await _checkRequestedFolder();
    // The same id twice would insert two queue rows.
    final uniqueIds = (await _libraryIdsFor(songIds))
        .toSet()
        .toList(growable: false);
    // Batch dedup: one query per data source instead of N queries per song.
    final activeSongIds = await _downloadQueueDao.getActiveSongIds();
    final cachedTracks = await _cacheDao.getCachedTracksForSongIds(uniqueIds);
    final songsById = <String, SongsTableData>{
      for (final song in await _libraryDao.getSongsByIds(uniqueIds))
        song.id: song,
    };

    final toEnqueue = <DownloadQueueTableCompanion>[];
    var promotedCount = 0;
    var queuedCount = 0;

    for (final songId in uniqueIds) {
      // Skip if already queued or downloading.
      if (activeSongIds.contains(songId)) continue;

      final song = songsById[songId];
      // Local-only deleted songs have nothing left to download.
      if (song?.serverDeletedAt != null) continue;

      // Skip if already permanently cached.
      final cached = cachedTracks[songId];
      if (cached?.cacheType == CacheType.permanent &&
          ((skipDownloaded &&
                  cached!.downloadStatus == DownloadStatus.complete) ||
              isCacheQualityCompatible(cached!, quality, format, song: song) &&
                  !(folderUsable && await _downloadGone(cached)))) {
        continue;
      }

      // Try rolling → permanent promotion.
      if (folderUsable &&
          cached?.cacheType == CacheType.rolling &&
          isCacheQualityCompatible(cached!, quality, format, song: song)) {
        final promoted = await promoteToPermanent(songId);
        if (promoted) {
          promotedCount++;
          continue;
        }
      }

      toEnqueue.add(
        DownloadQueueTableCompanion.insert(
          songId: Value(songId),
          albumId: Value(albumId),
          playlistId: Value(playlistId),
          quality: Value(quality),
          format: Value(format),
          status: DownloadStatus.queued,
          addedAt: DateTime.now(),
        ),
      );
    }

    if (toEnqueue.isNotEmpty) {
      if (folderUsable) {
        final expected = toEnqueue.fold<int>(0, (sum, item) {
          final song = songsById[item.songId.value];
          return sum +
              (song == null ? 0 : expectedDownloadBytes(song, quality));
        });
        if (expected > 0) await _checkSpace(expected, notice: true);
      }
      // The active ids above are stale by now: another enqueue may have
      // queued the same song. Check again where nothing can interleave.
      final inserted = await _downloadQueueDao.transaction(() async {
        final activeNow = await _downloadQueueDao.getActiveSongIds();
        final rows = toEnqueue
            .where((c) => !activeNow.contains(c.songId.value))
            .toList(growable: false);
        await _downloadQueueDao.removeFailedForSongIds(
          rows.map((c) => c.songId.value!),
        );
        await _downloadQueueDao.enqueueBatch(rows);
        return rows.length;
      });
      queuedCount = inserted;
      if (_folderProblem != null) await _recordQueueHold();
    }

    if (promotedCount > 0) {
      AppLogger.info(
        'DownloadService: Promoted $promotedCount rolling-cached tracks '
        'to permanent (saved bandwidth).',
      );
    }
    return queuedCount;
  }

  /// Whether the file of [track] is not there, so that a download the user
  /// asks for replaces its record. Documents of the active Android folder are
  /// left to the next start: each would cost a provider query.
  Future<bool> _downloadGone(CachedTracksTableData track) async {
    if (await _cacheDao.attachedDatabase.hasUnverifiedContainerPaths()) {
      return false;
    }
    final folder = _readCustomDownloadFolderPath()?.trim();
    try {
      if (_isSafRoot(folder) &&
          _isSafRoot(track.filePath) &&
          await _safStorage.isDescendant(
            treeUri: folder!,
            documentUri: track.filePath,
          )) {
        return false;
      }
      return !await _downloadExists(track.filePath);
    } on FileSystemException {
      // Unreadable is not gone.
      return false;
    }
  }

  /// Promote a rolling-cache track to permanent (no re-download needed).
  /// One at a time, and not while a download is filed, so the song is read, its
  /// name picked, copied and recorded with no other song filed in between.
  Future<bool> promoteToPermanent(String songId) =>
      _serializedFinalize(() => _promoteToPermanent(songId));

  /// [job] is the queue row the copy is for.
  Future<bool> _promoteToPermanent(
    String songId, {
    DownloadQueueTableData? job,
  }) async {
    final track = await _cacheDao.getCachedTrack(songId);
    if (track == null) return false;
    if (track.cacheType == CacheType.permanent) return true;

    final file = File(track.filePath);
    // Keep metadata access asynchronous so storage latency cannot stall UI.
    // ignore: avoid_slow_async_io
    if (!await file.exists()) return false;

    final song = (await _libraryDao.getSongsByIds(<String>[songId]))
        .firstOrNull;
    late String newPath;
    // Held, as a transfer holds its name: one starting now picks another.
    final reserved = <String>[];
    try {
      if (!await _checkSpace(await file.length())) return false;
      // A file that came to the picked name stays; a further one is picked.
      do {
        newPath = await _resolvePermanentPathForEntry(
          songId: songId,
          song: song,
          format: _resolveStoredFormat(track, song: song),
          reservedPaths: _reservedDownloadPaths,
        );
        if (_reservedDownloadPaths.add(newPath)) reserved.add(newPath);
        await Directory(p.dirname(newPath)).create(recursive: true);
      } while (!await _copyThroughPartFile(file, newPath));
    } on FileSystemException catch (e) {
      await _holdForFolderFailure(e);
      AppLogger.warning(
        'DownloadService: Failed to copy to permanent: ${e.runtimeType}',
      );
      return false;
    } finally {
      _reservedDownloadPaths.removeAll(reserved);
    }
    String? covered;
    final ({String? id, bool filed}) result;
    try {
      result = await _fileUnderCurrentId(
        songId: songId,
        job: job,
        locator: newPath,
        write: (id, old) async {
          if (old?.cacheType == CacheType.rolling) covered = old!.filePath;
          await _cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: id,
              filePath: newPath,
              fileSize: track.fileSize,
              format: track.format,
              bitRate: track.bitRate == null
                  ? const Value.absent()
                  : Value(track.bitRate),
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime.now(),
            ),
          );
        },
      );
    } on Object {
      await _discard(newPath);
      rethrow;
    }
    final id = result.id;
    if (id == null || !result.filed) {
      await _discard(newPath);
      return true;
    }
    // Only now that the record is written. A file a record names stays.
    await _libraryDao.cleanupRemovedCacheFiles([track.filePath, ?covered]);
    await _recordFinishedSidecar(id, newPath, track.fileSize, track.format);
    final filedSong = id == songId
        ? song
        : (await _libraryDao.getSongsByIds([id])).firstOrNull ?? song;
    if (filedSong != null) _keepExtras(id, filedSong);
    return true;
  }

  // ---------------------------------------------------------------------------
  // Processing
  // ---------------------------------------------------------------------------

  /// Starts queued downloads until [effectiveConcurrency] are running.
  ///
  /// Called whenever the queue, the network, or a setting changes, and when a
  /// worker finishes. Items still in their retry backoff are skipped, and a
  /// timer starts the pump again when the earliest backoff ends.
  Future<void> _processNext() async {
    if (_pumping) {
      _pumpRequested = true;
      return;
    }
    _pumping = true;
    try {
      do {
        _pumpRequested = false;
        await _fillWorkers();
      } while (_pumpRequested && !_stopped);
    } on Object catch (error) {
      if (!_standDown(error)) rethrow;
    } finally {
      _pumping = false;
    }
  }

  Future<void> _fillWorkers() async {
    // Before and after the read: a damaged database gets no work at all.
    if (_stopped || _maintenanceInProgress || _standDown()) return;
    if (_pausedUnread || _concurrencyUnread) await _loadQueueSettings();
    if (_stopped || _maintenanceInProgress || _standDown()) return;
    // After that read: it can take long enough for the user to clear the queue.
    final queue = await _downloadQueueDao.getQueuedItems();
    // Teardown during the await: the injected readers belong to a dead owner.
    if (_stopped || _disposed) return;
    final waiting = {
      for (final item in queue)
        if (_awaitsOwner(item)) item.id,
    };
    final allAwaitOwner = waiting.length == queue.length; // or nothing queued
    // Rows that wait for the next recovery are nothing left to try.
    if (queue.every(
          (item) =>
              _unreadableFinishes.contains(item.id) ||
              waiting.contains(item.id),
        ) &&
        _workers.isEmpty) {
      // Old refusals say nothing about the next batch.
      _endRefusals();
      if (_folderProblem == DownloadFolderProblem.serverRefused) {
        _setFolderProblem(null);
      }
      if (_folderProblem == null) _endReturnCheck();
      // A row that lost its server ends the batch without a worker to say so.
      if (queue.isNotEmpty && allAwaitOwner) {
        unawaited(_noticeIfDrained().catchError((_) {}));
      }
    }
    // In-flight workers may still requeue a no-space failure.
    if (_folderProblem == DownloadFolderProblem.noSpace &&
        _workers.isEmpty &&
        allAwaitOwner) {
      _setFolderProblem(null);
    }
    if (_folderProblem != null || !_readIsOnline()) {
      if (!_readIsOnline()) _retryTimer?.cancel();
      return;
    }
    if (!allAwaitOwner && !await _checkDownloadFolder()) return;
    if (_stopped || _disposed) return;
    if (_startupRecoveryPending) {
      await _recoverStartup();
      if (_startupRecoveryPending || _stopped || _disposed) return;
    }
    if (_workers.length >= effectiveConcurrency) {
      if (effectiveConcurrency == 0) {
        AppLogger.debug('DownloadService: queue held (paused or Wi-Fi only)');
      }
      return;
    }
    if (_playbackHoldTimer != null) return;
    final now = DateTime.now();
    DateTime? nextRetry;
    bool? pathsUnverified;
    for (final item in queue) {
      if (_stopped || _disposed || _maintenanceInProgress) return;
      if (_workers.length >= effectiveConcurrency) break;
      if (_workers.containsKey(item.id)) continue;
      // A finished-download journal at a path that may be stale waits for a
      // launch whose rebase succeeds, and one whose file cannot be read for
      // the next recovery; downloading again would overwrite it.
      if (hasFinishedJournal(item) &&
          (_unreadableFinishes.contains(item.id) ||
              (pathsUnverified ??= await _cacheDao.attachedDatabase
                  .hasUnverifiedContainerPaths()))) {
        continue;
      }
      if (_stopped || _disposed) return; // the await above may outlive us
      if (_awaitsOwner(item)) continue;
      final notBefore = _retryNotBefore[item.id];
      if (notBefore != null && notBefore.isAfter(now)) {
        if (nextRetry == null || notBefore.isBefore(nextRetry)) {
          nextRetry = notBefore;
        }
        continue;
      }
      _retryNotBefore.remove(item.id);
      if (item.songId == null) {
        // Malformed entry — remove.
        await _downloadQueueDao.remove(item.id);
        continue;
      }
      _startWorker(item);
    }
    _retryTimer?.cancel();
    _retryTimer = nextRetry == null
        ? null
        : Timer(nextRetry.difference(now), () {
            if (!_stopped) unawaited(_processNext());
          });
  }

  /// Whether [item] holds the intent of a finished file, not of a transfer.
  static bool hasFinishedJournal(DownloadQueueTableData item) {
    final journal = item.finishJournal;
    if (journal == null) return false;
    try {
      return (jsonDecode(journal) as Map<String, dynamic>)['phase'] !=
          'transferring';
    } on Object {
      return true;
    }
  }

  void _startWorker(DownloadQueueTableData item) {
    final worker = _downloadItem(item)
        .catchError((Object error, StackTrace stackTrace) {
          AppLogger.warning(
            'DownloadService: Worker for ${item.songId} failed: '
            '$error\n$stackTrace',
          );
        })
        .whenComplete(() {
          _workers.removeWhere((id, _) => id == item.id);
          _cancelReasons.remove(item.id);
          if (!_stopped) unawaited(_processNext());
          unawaited(_noticeIfDrained().catchError((_) {}));
        });
    _workers[item.id] = worker;
    if (_workers.length > _peakActiveDownloads) {
      _peakActiveDownloads = _workers.length;
    }
  }

  /// Runs [action] after every earlier finishing step has completed.
  Future<T> _serializedFinalize<T>(Future<T> Function() action) async {
    final previous = _finalizeTail;
    final done = Completer<void>();
    _finalizeTail = done.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      if (identical(_finalizeTail, done.future)) _finalizeTail = null;
      done.complete();
    }
  }

  void _reportTransferProgress(int id, String title, int received, int total) {
    _transferProgress[id] = (title: title, received: received, total: total);
    final transfers = _transferProgress.values;
    final totalBytes = transfers.fold<int>(0, (sum, t) => sum + t.total);
    final receivedBytes = transfers.fold<int>(0, (sum, t) => sum + t.received);
    unawaited(
      DownloadNotifier.showProgress(
        readLocalizations: _readLocalizations,
        title: (l10n) => transfers.length == 1
            ? transfers.single.title
            : l10n.notificationDownloadProgressMultiple(transfers.length),
        received: receivedBytes,
        total: totalBytes,
      ),
    );
  }

  /// Forgets [id]'s progress; the notification goes when no transfer is left.
  Future<void> _endTransferProgress(int id) async {
    _transferProgress.remove(id);
    if (_transferProgress.isEmpty) {
      await DownloadNotifier.dismissProgress().catchError((_) {});
    }
  }

  Future<void> _downloadItem(DownloadQueueTableData item) async {
    final songId = item.songId!;
    // Resolve destination file early so we can clean up on failure. The
    // download is written to [partFile] and renamed to [destFile] only when
    // complete, so an interrupted download never looks like a finished file.
    File? destFile;
    File? partFile;
    var renamed = false;
    var registered = false;
    var writingProvider = false;
    String? reservedPath;

    try {
      // A download the song gets after this one came from elsewhere: it stays.
      final heldBefore = await _permanentPath(songId);
      if (await _completeFromCompatibleCache(item) || _folderProblem != null) {
        return;
      }
      final source = _sourceFor(songId);
      if (source == null) {
        // The owner went away after the pick: leave the row as it is.
        if (_isConnected()) {
          _awaitingOwner.add(item.id);
          return;
        }
        AppLogger.warning('DownloadService: No API client, skipping $songId');
        await _handleFailure(
          item,
          DownloadFailureReason.network,
          detail: 'No server connection',
        );
        return;
      }

      _awaitingOwner.remove(item.id);

      // Resolve destination file.
      final songs = await _libraryDao.getSongsByIds(<String>[songId]);
      if (songs.isEmpty || songs.first.serverDeletedAt != null) {
        AppLogger.warning(
          'DownloadService: Removing stale queue item for unavailable song $songId',
        );
        // Joined since the pick: the row stays, to be picked under its new id.
        await _downloadQueueDao.removeForSong(item.id, songId);
        return;
      }
      final song = songs.first;
      final songTitle = song.title;

      // Cancelled (removed, paused, stopped) before the transfer started.
      if (_stopped || _cancelReasons.containsKey(item.id)) {
        if (_cancelReasons[item.id] == _CancelReason.remove) {
          await _downloadQueueDao.removeForSong(item.id, songId);
        }
        return;
      }

      final expected = expectedDownloadBytes(song, item.quality);
      final hasSpace = await _serializedFinalize(() async {
        if (_folderProblem != null) return false;
        if (!await _checkSpace(expected)) return false;
        _spaceReservations[item.id] = expected + expected ~/ 10;
        return true;
      });
      if (!hasSpace) {
        await _downloadQueueDao.recordFailure(
          item.id,
          _holdReason ?? DownloadFailureReason.noSpace,
          status: DownloadStatus.queued,
        );
        return;
      }
      // Mark as downloading. No row: the list [item] came from was read before
      // an earlier run finished it.
      if (await _downloadQueueDao.updateStatus(
            item.id,
            DownloadStatus.downloading,
          ) ==
          0) {
        return;
      }

      final downloadUri = _resolveDownloadUri(
        api: source,
        songId: songId,
        quality: item.quality,
        format: item.format,
      );
      final resolvedDest = destFile = await _resolveDownloadFile(song, item);
      reservedPath = resolvedDest.path;
      _reservedDownloadPaths.add(reservedPath);
      final part = File('${resolvedDest.path}$downloadPartSuffix');
      // An existing part name in a user folder is not proof of ownership.
      // Refuse it before Dio can truncate it or failure cleanup can remove it.
      // Keep storage latency off the UI isolate.
      // ignore: avoid_slow_async_io
      if (await FileSystemEntity.type(part.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw FileSystemException(
          'The temporary download name is occupied.',
          part.path,
        );
      }
      await _downloadQueueDao.writeFinishJournal(
        item.id,
        jsonEncode({'phase': 'transferring', 'partPath': part.path}),
      );
      partFile = part;

      final cancelToken = _activeTransfers[item.id] = CancelToken();
      if (_cancelReasons[item.id] case final reason?) {
        cancelToken.cancel(reason.name);
      }
      // Dio reports every received chunk. Persist progress at most twice a
      // second, in whole percent steps: each write re-emits the download
      // queue and album download badges to every watching screen.
      var lastPersistedProgress = -1.0;
      final sincePersisted = Stopwatch()..start();
      // A transcode streams with no Content-Length: measure it against the
      // duration x bitrate estimate instead, held below 100% so an overshoot
      // never bypasses the write throttle. Format-only transcodes have no
      // bitrate to estimate from and report no progress.
      final estimatedTotal = item.quality != null;
      final response = await _dio.downloadUri(
        downloadUri,
        part.path,
        cancelToken: cancelToken,
        onReceiveProgress: (received, announced) {
          final total = announced > 0
              ? announced
              : (estimatedTotal ? expected : 0);
          if (!_stopped && total > 0) {
            final progress = (received / total).clamp(
              0.0,
              announced > 0 ? 1.0 : 0.99,
            );
            if (!shouldPersistDownloadProgress(
              previous: lastPersistedProgress,
              next: progress,
              sinceLastWrite: sincePersisted.elapsed,
            )) {
              return;
            }
            lastPersistedProgress = progress;
            sincePersisted.reset();
            _trackProgressWrite(
              _downloadQueueDao.updateProgress(item.id, progress),
            );
            _reportTransferProgress(
              item.id,
              songTitle,
              received.clamp(0, total),
              total,
            );
          }
        },
      );
      _activeTransfers.remove(item.id);

      if (_stopped) {
        await tryDeleteFile(partFile);
        return;
      }

      final statusCode = response.statusCode;
      final contentType = response.headers.value(Headers.contentTypeHeader);
      if (statusCode != null &&
          statusCode >= 200 &&
          statusCode < 300 &&
          isNonAudioContentType(contentType)) {
        // A Subsonic error document (XML/JSON/HTML) with a success status is
        // never registered as audio.
        await tryDeleteFile(partFile);
        await _handleFailure(
          item,
          DownloadFailureReason.notAudio,
          detail: 'Non-audio response',
        );
      } else if (statusCode != null && statusCode >= 200 && statusCode < 300) {
        final transcoded = item.quality != null || item.format != null;
        final requestedFormat = _resolveFormat(song, item);
        // The server names what it actually sent: a server without the
        // requested encoder may send the original file instead.
        final format = transcoded
            ? downloadedFormatFor(
                requested: requestedFormat,
                contentType: contentType,
              )
            : requestedFormat;
        final bitRate = format == requestedFormat
            ? _resolveBitRate(song, item)
            : song.bitRate;
        final written = await part.length();
        final contentLength = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        );
        // Native Dio decompresses encoded responses, while Content-Length
        // still measures the encoded body. Compare only identity bodies.
        final contentEncoding = response.headers
            .value(Headers.contentEncodingHeader)
            ?.trim()
            .toLowerCase();
        final identityBody =
            contentEncoding == null ||
            contentEncoding.isEmpty ||
            contentEncoding == 'identity';
        if (written == 0 ||
            (!transcoded &&
                identityBody &&
                contentLength != null &&
                written != contentLength) ||
            // A server's error text or a cut transcode must not replace a good
            // file. Quiet music can take far less than its bitrate.
            (item.priority >= replacesDownloadPriority &&
                item.quality != null &&
                written * 10 < math.min(expected, song.size ?? expected))) {
          await tryDeleteFile(part);
          await _handleFailure(
            item,
            DownloadFailureReason.truncated,
            detail: contentLength == null
                ? 'Empty file'
                : '$written / $contentLength bytes',
          );
          return;
        }
        var target = resolvedDest;
        await _serializedFinalize(() async {
          // No row: cancelled, or joined to a song that has its own job.
          final idNow = await _songIdNow(item);
          if (_stopped ||
              idNow == null ||
              _cancelReasons[item.id] == _CancelReason.remove) {
            await tryDeleteFile(part);
            if (!_stopped) await _downloadQueueDao.remove(item.id);
            return;
          }
          if (format != requestedFormat &&
              !_isSafRoot(_readCustomDownloadFolderPath())) {
            target = File(
              await _permanentPathResolver.resolveSongPath(
                song: song,
                extension: format,
                reservedPaths: _reservedDownloadPaths,
              ),
            );
          }
          // The name was free when the transfer began. A file that came there
          // since, also while the intent is written, stays.
          do {
            if (await _isOtherFile(songId, target)) {
              target = File(
                _permanentPathResolver.resolveSongPathInDirectory(
                  rootDirectory: target.parent.parent,
                  song: song,
                  extension: format,
                  reservedPaths: _reservedDownloadPaths,
                ),
              );
            }
            await _writeFinishIntent(item, target.path, part, format, bitRate);
          } while (!await renameWithRetry(
            part,
            target.path,
            isTaken: () => _isOtherFile(songId, target),
          ));
          destFile = target;
          renamed = true;
          // Tag before measuring, so the registered size is the final one.
          // Tags only help a later rescan; they never cost the download.
          try {
            await _permanentDownloadImportService.writeIdentityTags(
              target,
              idNow,
            );
          } on Object catch (error) {
            AppLogger.warning(
              'DownloadService: Identity tags not written for $idNow: $error',
            );
          }
          // Register in cached_tracks as permanent.
          // Keep metadata access asynchronous so storage latency cannot stall UI.
          // ignore: avoid_slow_async_io
          final stat = await target.stat();
          await _writeFinishIntent(
            item,
            target.path,
            target,
            format,
            bitRate,
            phase: 'published',
            publicationLocator: target.path,
          );
          _reportNetworkUsage?.call(
            category: NetworkUsageCategory.download,
            bytes: stat.size,
          );

          var locator = target.path;
          String? treeUri;
          String? relativePath;
          if (_isSafRoot(_readCustomDownloadFolderPath())) {
            treeUri = _readCustomDownloadFolderPath()!;
            var name = _safRelativePathFor(song, format);
            var taken = await _safStorage.findDocument(
              treeUri: treeUri,
              relativePath: name,
            );
            // The download being replaced stays until the new one is
            // recorded, so the new one takes a further name.
            for (
              var copy = 2;
              taken != null &&
                  item.priority >= replacesDownloadPriority &&
                  copy < 5;
              copy++
            ) {
              name = _safRelativePathFor(song, format, copy: copy);
              taken = await _safStorage.findDocument(
                treeUri: treeUri,
                relativePath: name,
              );
            }
            relativePath = name;
            if (taken != null) {
              throw const FileSystemException(
                'A document with this name already exists.',
              );
            }
            await _writeFinishIntent(
              item,
              target.path,
              target,
              format,
              bitRate,
              treeUri: treeUri,
              relativePath: relativePath,
            );
            writingProvider = true;
            locator = await _safStorage.writeFromFile(
              treeUri: treeUri,
              relativePath: relativePath,
              source: target,
              mimeType: audioMimeTypeFor(format),
              replace: false,
            );
            writingProvider = false;
          }
          if (treeUri != null) {
            await _writeFinishIntent(
              item,
              target.path,
              target,
              format,
              bitRate,
              treeUri: treeUri,
              relativePath: relativePath,
              phase: 'published',
              publicationLocator: locator,
            );
          }
          final finishedId = await _registerFinished(
            item,
            locator,
            stat.size,
            format,
            bitRate,
            isSaf: treeUri != null,
            heldBefore: heldBefore,
          );
          registered = true;
          if (finishedId == null) {
            if (treeUri != null) await tryDeleteFile(target);
            return;
          }
          final finished = finishedId == songId
              ? song
              : (await _libraryDao.getSongsByIds([finishedId])).firstOrNull ??
                    song;
          // One that ends during the hold leaves the next return one request.
          if (_folderProblem != DownloadFolderProblem.serverRefused) {
            _endRefusals();
          }
          await _recordFinishedSidecar(
            finishedId,
            locator,
            stat.size,
            format,
            treeUri: treeUri,
            relativePath: relativePath,
          );
          if (treeUri != null) await tryDeleteFile(target);

          _completedSinceNotice++;
          _trackBackgroundTask(
            DownloadNotifier.showComplete(
              readLocalizations: _readLocalizations,
              title: (l10n) =>
                  l10n.notificationDownloadCompleteTitle(songTitle),
            ).catchError((_) {}),
          );

          // Cover art and lyrics, from the client there is now.
          _keepExtras(finishedId, finished);

          AppLogger.info(
            'DownloadService: Completed download for $finishedId '
            '(${stat.size} bytes, $format)',
          );
        });
      } else {
        await tryDeleteFile(partFile);
        if (statusCode == 404 || statusCode == 410) {
          await _libraryDao.markSongsSuspectedMissing(<String>[songId]);
        }
        await _handleFailure(
          item,
          _httpFailure(statusCode),
          detail: 'HTTP $statusCode',
          refused: _isRefusal(statusCode),
        );
      }
    } on DownloadFolderUnavailableException catch (error) {
      await tryDeleteFile(partFile);
      if (_isNoSpaceError(error)) {
        await _handleFileFailure(item, error, providerWrite: writingProvider);
      } else {
        _setFolderProblem(error.problem);
        AppLogger.warning(
          'DownloadService: download of ${item.songId} held '
          '(${_holdReason!.name}): ${_errorDetail(error)}',
        );
        await _downloadQueueDao.recordFailure(
          item.id,
          _holdReason!,
          detail: _errorDetail(error),
          status: DownloadStatus.queued,
        );
      }
    } on FileSystemException catch (error) {
      await tryDeleteFile(partFile);
      if (renamed && !registered) await tryDeleteFile(destFile);
      await _handleFileFailure(item, error, providerWrite: writingProvider);
    } on DioException catch (error) {
      await tryDeleteFile(partFile);
      if (error.type == DioExceptionType.cancel) {
        if (_cancelReasons[item.id] == _CancelReason.remove) {
          await _downloadQueueDao.remove(item.id);
        } else if (!_stopped) {
          await _downloadQueueDao.updateStatus(item.id, DownloadStatus.queued);
          if (_holdReason case final reason?) {
            await _downloadQueueDao.recordFailure(
              item.id,
              reason,
              status: DownloadStatus.queued,
            );
          }
        }
      } else if (error.error case final FileSystemException fileError) {
        await _handleFileFailure(
          item,
          fileError,
          providerWrite: writingProvider,
        );
      } else {
        final code = error.response?.statusCode;
        if (code == 404 || code == 410) {
          await _libraryDao.markSongsSuspectedMissing(<String>[songId]);
        }
        final reason = code != null
            ? _httpFailure(code)
            : switch (error.type) {
                DioExceptionType.connectionTimeout ||
                DioExceptionType.sendTimeout ||
                DioExceptionType.receiveTimeout =>
                  DownloadFailureReason.timeout,
                DioExceptionType.connectionError =>
                  DownloadFailureReason.network,
                _ => DownloadFailureReason.unknown,
              };
        await _handleFailure(
          item,
          reason,
          detail: code != null
              ? 'HTTP $code'
              : _underlyingErrorDetail(error) ?? error.type.name,
          refused: _isRefusal(code),
        );
      }
    } on Object catch (error) {
      await tryDeleteFile(partFile);
      if (renamed && !registered) await tryDeleteFile(destFile);
      await _handleFailure(
        item,
        DownloadFailureReason.unknown,
        detail: _errorDetail(error),
      );
    } finally {
      _spaceReservations.remove(item.id);
      _activeTransfers.remove(item.id);
      if (reservedPath != null) _reservedDownloadPaths.remove(reservedPath);
      await _endTransferProgress(item.id);
    }
  }

  static final RegExp _quoted = RegExp(r''''[^']*'|"[^"]*"''');
  static final RegExp _barePath = RegExp(
    r"""content://\S|file://\S|[A-Za-z]:\\|(?<![\w.])/\S""",
  );

  /// [text] when it carries no file path or URI, else "(details omitted)": a
  /// copied failure detail goes into public bug reports, and a path can
  /// continue past any pattern (spaces, apostrophes, quotes). Any path
  /// start, or a separator left once quoted text is removed, drops it whole.
  static String _withoutPaths(String text) {
    final unquoted = text.replaceAll(_quoted, '<text>');
    if (_barePath.hasMatch(text) || unquoted.contains(RegExp(r'[/\\]'))) {
      return '(details omitted)';
    }
    return unquoted;
  }

  /// An OS error message: operating-system text, never a user path, so only
  /// an accidental path start omits it ("Input/output error" stays).
  static String _osMessage(String text) =>
      _barePath.hasMatch(text) ? '(details omitted)' : text;

  /// A short description of a local write or platform failure for the failure
  /// detail: the type and message, and the OS error when there is one, with
  /// paths and credentials removed.
  static String _errorDetail(Object error) {
    final text = switch (error) {
      FileSystemException(:final message, :final osError) =>
        'FileSystemException: ${_withoutPaths(message)}'
            '${osError == null ? '' : ' (OS error ${osError.errorCode}: ${_osMessage(osError.message)})'}',
      PlatformException(:final code, :final message) =>
        'PlatformException: ${_withoutPaths(code)}'
            '${message == null ? '' : ': ${_withoutPaths(message)}'}',
      _ => _withoutPaths('${error.runtimeType}: $error'),
    };
    final redacted = redactServerHost(redactCredentialQueryParameters(text));
    return redacted.length <= 200 ? redacted : redacted.substring(0, 200);
  }

  /// The transport error behind [error] (for example "Connection closed while
  /// receiving data"), for the failure detail. The message of an
  /// `HttpException` quotes the request URL, so credentials and the server
  /// host are redacted.
  static String? _underlyingErrorDetail(DioException error) {
    final text = error.error?.toString().trim();
    if (text == null || text.isEmpty) return null;
    final redacted = redactServerHost(
      redactCredentialQueryParameters(text),
      host: error.requestOptions.uri.host,
    );
    return redacted.length <= 200 ? redacted : redacted.substring(0, 200);
  }

  /// Whether a file is at [target] that is not the recorded download of
  /// [songId]. That one, back while its song was fetched again, is replaced,
  /// and so is a staging file that a stop left behind.
  Future<bool> _isOtherFile(String songId, File target) async {
    if (p.basename(target.path).startsWith(_safStagingPrefix)) return false;
    // Keep storage latency off the UI isolate.
    // ignore: avoid_slow_async_io
    if (!await target.exists()) return false;
    final recorded = await _cacheDao.getCachedTrack(songId);
    return recorded?.cacheType != CacheType.permanent ||
        recorded!.fileSize != await target.length() ||
        !await _isSameFile(recorded.filePath, target.path);
  }

  Future<void> _writeFinishIntent(
    DownloadQueueTableData item,
    String path,
    File verifiedFile,
    String format,
    int? bitRate, {
    String? treeUri,
    String? relativePath,
    String phase = 'verified',
    String? publicationLocator,
    int? recoveryGeneration,
  }) async {
    final digest = await sha256.bind(verifiedFile.openRead()).first;
    final size = await verifiedFile.length();
    _checkRecovery(recoveryGeneration);
    await _downloadQueueDao.writeFinishJournal(
      item.id,
      jsonEncode({
        'phase': phase,
        'publicationLocator': publicationLocator,
        'path': path,
        if (verifiedFile.path.endsWith(downloadPartSuffix))
          'partPath': verifiedFile.path,
        'size': size,
        'sha256': digest.toString(),
        'format': format,
        'bitRate': bitRate,
        'treeUri': treeUri,
        'relativePath': relativePath,
      }),
    );
  }

  Future<String?> _songIdNow(DownloadQueueTableData item) async =>
      (await _downloadQueueDao.findById(item.id))?.songId;

  Future<String?> _permanentPath(String songId) async {
    final track = await _cacheDao.getCachedTrack(songId);
    return track?.cacheType == CacheType.permanent ? track!.filePath : null;
  }

  /// Removes a finished file that no record will name.
  Future<void> _discard(String locator) async {
    try {
      // A SAF document is always one this worker created. A path may be a
      // file that came back and that a record still names.
      if (_isSafRoot(locator)) {
        await _safStorage.delete(locator);
      } else {
        await _libraryDao.cleanupRemovedCacheFiles([locator]);
      }
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Spare download not removed: ${error.runtimeType}',
      );
    }
  }

  /// Files [locator] as the download of the song [job] names now (without a
  /// job: the one [songId] was joined to), in one transaction, so that a join
  /// cannot slip between that read and [write]. [job]'s row goes with it.
  ///
  /// A download that song has elsewhere stays, when its file is there, unless
  /// the job started with it ([heldBefore]) or [replaces] it: then nothing is
  /// written and `filed` is false. Files are looked at outside the transaction,
  /// and again when the song or its record changed meanwhile. A null `id`
  /// means the job is gone.
  Future<({String? id, bool filed})> _fileUnderCurrentId({
    required String songId,
    required String locator,
    required Future<void> Function(String id, CachedTracksTableData? old) write,
    DownloadQueueTableData? job,
    String? heldBefore,
    bool replaces = false,
    int? recoveryGeneration,
  }) async {
    Future<String?> idNow() async => job != null
        ? await _songIdNow(job)
        : await _cacheDao.attachedDatabase.songIdentityDao.resolveCanonicalId(
            songId,
          );
    for (var attempt = 0; attempt < 5; attempt++) {
      final id = await idNow();
      final other = id == null || replaces ? null : await _permanentPath(id);
      var spare = id == null;
      if (other != null && other != heldBefore && other != locator) {
        try {
          spare =
              !await _isSameFile(other, locator) &&
              await _downloadExists(other);
        } on Object catch (error) {
          // Recovery keeps its journal and the file for the next start.
          if (recoveryGeneration != null) rethrow;
          // The other record stays and the job is tried again. A document left
          // behind would refuse that try as "already exists".
          if (_isSafRoot(locator)) await _discard(locator);
          throw StateError(
            'The other download could not be checked: ${error.runtimeType}',
          );
        }
      }
      final settled = await _downloadQueueDao.transaction(() async {
        _checkRecovery(recoveryGeneration);
        if (await idNow() != id) return false;
        if (id == null) return true;
        if (!replaces && await _permanentPath(id) != other) return false;
        if (!spare) await write(id, await _cacheDao.getCachedTrack(id));
        _checkRecovery(recoveryGeneration);
        if (job != null) await _downloadQueueDao.remove(job.id);
        _checkRecovery(recoveryGeneration);
        return true;
      });
      if (settled) return (id: id, filed: !spare);
    }
    const changing = 'The song changed too often while it was filed.';
    if (recoveryGeneration != null) throw const FileSystemException(changing);
    if (_isSafRoot(locator)) await _discard(locator);
    throw StateError(changing);
  }

  /// Records the finished file under the song its queue row names now, and
  /// returns that id. Returns null, with the file deleted, when the row is
  /// gone or the song it moved to has a download already.
  Future<String?> _registerFinished(
    DownloadQueueTableData item,
    String locator,
    int size,
    String format,
    int? bitRate, {
    bool isSaf = false,
    String? heldBefore,
    int? recoveryGeneration,
  }) async {
    _endReturnCheck();
    String? replaced;
    var confirmed = false;
    final replaces = item.priority >= replacesDownloadPriority;
    final result = await _fileUnderCurrentId(
      songId: item.songId!,
      job: item,
      locator: locator,
      heldBefore: heldBefore,
      replaces: replaces,
      recoveryGeneration: recoveryGeneration,
      write: (id, old) async {
        // Not only a quality change: a join can put a download here.
        if (old?.cacheType == CacheType.permanent && old!.filePath != locator) {
          replaced = old.filePath;
        }
        if (replaces) {
          // Read here: a folder change may have taken the agreement back.
          final row = await _downloadQueueDao.findById(item.id);
          confirmed =
              replaced != null &&
              row!.priority == _confirmedPriority(replaced!);
        }
        await _cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: id,
            filePath: locator,
            storageKind: Value(isSaf ? 'androidSaf' : 'filesystem'),
            fileSize: size,
            format: format,
            bitRate: Value(bitRate),
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
      },
    );
    final songId = result.id;
    if (songId == null || !result.filed) {
      await _discard(locator);
      return null;
    }
    final old = replaced;
    if (old == null || (!confirmed && await _mayBeOwn(old))) return songId;
    // Under the id the job started with, which the player may still name.
    _replacedInQueue[old] = (songId: item.songId!, confirmed: confirmed);
    await _releaseReplaced(old);
    return songId;
  }

  /// Deletes the file a new download replaced, once the new one is recorded.
  /// One that may be the person's own goes only when [confirmed]. A failure
  /// (a file in use, a revoked grant) only leaves the old file behind; it must
  /// never fail the finished download.
  Future<void> _deleteReplaced(
    String songId,
    String old, {
    required bool confirmed,
  }) async {
    try {
      final current = (await _cacheDao.getCachedTrack(songId))?.filePath;
      if (current != null &&
          (p.equals(old, current) ||
              (!_isSafRoot(old) && await _isSameFile(old, current)))) {
        return;
      }
      // An import can have made it the download of another song, and can name it
      // through another spelling of the folder.
      for (final track in await _cacheDao.getCachedTracks()) {
        if (p.equals(track.filePath, old) ||
            (!_isSafRoot(old) &&
                p.basename(track.filePath) == p.basename(old) &&
                await _isSameFile(old, track.filePath))) {
          return;
        }
      }
      // Looked at again: the chosen folder can have changed since the finish.
      if (!confirmed && await _mayBeOwn(old)) return;
      await _deletePermanentLocator(old);
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Replaced download not deleted: ${error.runtimeType}',
      );
    }
  }

  Future<void> _recordFinishedSidecar(
    String songId,
    String locator,
    int size,
    String format, {
    String? treeUri,
    String? relativePath,
  }) async {
    try {
      if (treeUri != null && relativePath != null) {
        await _permanentDownloadImportService.recordDownloadedSafEntries(
          treeUri: treeUri,
          entries: [
            (
              relativePath: relativePath,
              fileSize: size,
              songId: songId,
              format: format,
            ),
          ],
        );
      } else {
        await _permanentDownloadImportService.recordDownloaded(
          root: await _permanentDirectory(),
          file: File(locator),
          songId: songId,
          format: format,
        );
      }
    } on Object catch (error) {
      AppLogger.warning(
        'Download folder index could not be updated: ${error.runtimeType}',
      );
    }
  }

  /// Replays only files whose bytes match the verified, owned finish intent.
  ///
  /// A part file is deliberately never resumed, even when it is complete.
  Future<void> _reconcileFinishedDownloads(int generation) async {
    // Stale journal paths would read as missing files and requeue valid
    // downloads; a launch whose rebase succeeds rewrites them first.
    if (await _pathsUnverified()) return;
    _unreadableFinishes.clear();
    for (final item in await _downloadQueueDao.watchQueue().first) {
      _checkRecovery(generation);
      if (item.finishJournal == null || item.songId == null) continue;
      File? staged;
      try {
        final journal = jsonDecode(item.finishJournal!) as Map<String, dynamic>;
        if (journal['phase'] == 'conflict') continue;
        if (journal['phase'] == 'transferring') {
          await _downloadQueueDao.retry(item.id);
          continue;
        }
        final path = journal['path'] as String;
        final size = journal['size'] as int;
        final format = journal['format'] as String;
        final treeUri = journal['treeUri'] as String?;
        final relativePath = journal['relativePath'] as String?;
        String? locator = path;
        if (treeUri != null && relativePath != null) {
          locator = await _safStorage.findDocument(
            treeUri: treeUri,
            relativePath: relativePath,
          );
          if (locator != null) staged = await _safStorage.materialize(locator);
        }
        final file = staged ?? File(path);
        final exists =
            locator != null && await _filesystemDownloadExists(file.path);
        final publicationMatches =
            journal['publicationLocator'] == null ||
            journal['publicationLocator'] == locator;
        final valid =
            publicationMatches &&
            exists &&
            size > 0 &&
            await file.length() == size &&
            (await sha256.bind(file.openRead()).first).toString() ==
                journal['sha256'];
        _checkRecovery(generation);
        if (valid) {
          if (treeUri == null) {
            try {
              await _permanentDownloadImportService.writeIdentityTags(
                file,
                item.songId!,
              );
            } on Object catch (error) {
              AppLogger.warning(
                'Recovered download tags could not be written: ${error.runtimeType}',
              );
            }
            await _writeFinishIntent(
              item,
              path,
              file,
              format,
              journal['bitRate'] as int?,
              phase: 'published',
              publicationLocator: path,
              recoveryGeneration: generation,
            );
          }
          final finishedSize = await file.length();
          final finishedId = await _registerFinished(
            item,
            locator,
            finishedSize,
            format,
            journal['bitRate'] as int?,
            isSaf: treeUri != null,
            recoveryGeneration: generation,
          );
          _checkRecovery(generation);
          if (finishedId != null) {
            await _recordFinishedSidecar(
              finishedId,
              locator,
              finishedSize,
              format,
              treeUri: treeUri,
              relativePath: relativePath,
            );
          }
          _checkRecovery(generation);
          if (treeUri != null) await tryDeleteFile(File(path));
        } else {
          // A pathname intent, even after publication, cannot prove ownership
          // of replacement contents. Preserve conflicts and their references.
          if (exists) {
            AppLogger.warning(
              'Leaving mismatching finish destination unchanged.',
            );
            await _downloadQueueDao.writeFinishJournal(
              item.id,
              jsonEncode({...journal, 'phase': 'conflict'}),
            );
            await _downloadQueueDao.updateStatus(
              item.id,
              DownloadStatus.queued,
            );
          } else if (!await _checkDownloadFolder()) {
            // Its drive went away after the folder check: keep the intent.
            return;
          } else {
            await _downloadQueueDao.retry(item.id);
          }
          _checkRecovery(generation);
          if (treeUri != null) await tryDeleteFile(File(path));
        }
      } on FileSystemException catch (error) {
        _checkRecovery(generation);
        // Inaccessible storage is not missing: keep the intent for repair.
        // No worker may overwrite it before the next recovery reads it, and
        // that holds before anything below can yield.
        _unreadableFinishes.add(item.id);
        await _downloadQueueDao.recordFailure(
          item.id,
          _isPermissionError(error)
              ? DownloadFailureReason.permission
              : DownloadFailureReason.unknown,
          detail: _errorDetail(error),
          status: DownloadStatus.queued,
        );
        if (!await _refusesOneFileOnly(error)) {
          await _holdForFolderFailure(error);
        }
      } on FormatException {
        _checkRecovery(generation);
        await _downloadQueueDao.retry(item.id);
      } finally {
        await tryDeleteFile(staged);
      }
    }
  }

  Future<bool> _downloadExists(String locator) => _isSafRoot(locator)
      ? _safStorage.exists(locator)
      : _filesystemDownloadExists(locator);

  /// Checks filesystem presence without hiding access or I/O errors.
  ///
  /// Unlike stat/exists, length exposes failures. Only an explicit missing-path
  /// errno permits forgetting a permanent download.
  Future<bool> _filesystemDownloadExists(String path) async {
    try {
      await File(path).length();
      return true;
    } on FileSystemException catch (error) {
      final missingCodes = Platform.isWindows ? const [2, 3] : const [2];
      if (missingCodes.contains(error.osError?.errorCode)) return false;
      rethrow;
    }
  }

  /// A failed iOS container path rebase leaves stored paths possibly stale:
  /// startup recovery must not drop, requeue or delete anything for them.
  Future<bool> _pathsUnverified() async {
    if (!await _cacheDao.attachedDatabase.hasUnverifiedContainerPaths()) {
      return false;
    }
    AppLogger.warning(
      'Download recovery skipped: stored paths are unverified.',
    );
    return true;
  }

  Future<void> _reconcileMissingDownloads(int generation) async {
    if (await _pathsUnverified()) return;
    final entries = await _cacheDao.getPermanentEntries();
    if (entries.isEmpty) return;
    // iOS has no user folder to disconnect, so every record is checked,
    // including old ones that point into the former app-support location.
    final folder = _isIOS || !_readCustomDownloadFolderEnabled()
        ? null
        : _readCustomDownloadFolderPath()?.trim();
    final folderIdentity = folder == null || _isSafRoot(folder)
        ? null
        : await DownloadRootIdentity.resolve(folder);
    DownloadRootIdentity? appAudio;
    // Only app storage and the active folder have been seen to be there.
    // Retained references to another user folder are not evidence of a deleted
    // file, and must not hold downloads or fetch them again.
    Future<bool> storageSeen(String locator) async {
      if (_isIOS) return true;
      if (folder != null && _isSafRoot(folder) && _isSafRoot(locator)) {
        return await _safStorage.isDescendant(
          treeUri: folder,
          documentUri: locator,
        );
      }
      if (folderIdentity != null && await _isInside(folderIdentity, locator)) {
        return true;
      }
      return await _isInside(appAudio ??= await _appAudioIdentity(), locator);
    }

    var missing = <CachedTracksTableData>[];
    final present = <CachedTracksTableData>[];
    // One good folder check covers the rest of the scan: an unreadable record
    // stays either way.
    var folderChecksOut = false;
    for (final entry in entries) {
      _checkRecovery(generation);
      try {
        if (!await storageSeen(entry.filePath)) continue;
        (await _downloadExists(entry.filePath) ? present : missing).add(entry);
      } on FileSystemException catch (error) {
        _checkRecovery(generation);
        // Unreadable is neither present nor deleted: the record stays.
        if (folderChecksOut && _isPermissionError(error)) continue;
        if (await _refusesOneFileOnly(error)) {
          folderChecksOut = true;
        } else {
          await _holdForFolderFailure(error);
        }
      }
    }
    // A drive that went away during the scan, even for a moment, makes files
    // look deleted. Forget only those still missing between two folder checks.
    if (folder != null && missing.isNotEmpty) {
      if (!await _checkDownloadFolder()) return;
      final stillMissing = <CachedTracksTableData>[];
      for (final entry in missing) {
        _checkRecovery(generation);
        try {
          if (!await _downloadExists(entry.filePath)) stillMissing.add(entry);
        } on FileSystemException {
          // Unreadable is not deleted; the next start looks again.
        }
      }
      if (stillMissing.isNotEmpty && !await _checkDownloadFolder()) return;
      missing = stillMissing;
    }
    _checkRecovery(generation);
    var indexed = const <String>{};
    if (folderIdentity != null) {
      indexed = _permanentDownloadImportService.indexedKeys(folderIdentity);
      await _indexUnlisted(folderIdentity, present, indexed);
    }
    for (final entry in missing) {
      _checkRecovery(generation);
      // Only the index of the folder itself proves that the file was here: the
      // mount point of an absent drive can hold files of its own.
      if (folderIdentity?.keyFor(entry.filePath) case final key?
          when !indexed.contains(folderIdentity!.lookupKey(key))) {
        continue;
      }
      final song = (await _libraryDao.getSongsByIds([entry.songId]))
          .firstOrNull;
      await _downloadQueueDao.transaction(() async {
        _checkRecovery(generation);
        await _cacheDao.removeCachedTrack(entry.songId);
        _checkRecovery(generation);
        if (song?.serverDeletedAt != null) {
          // A song the server no longer has existed only for this download,
          // unless the user liked, rated, played or listed it.
          await _libraryDao.deleteLocalOnlySong(entry.songId);
          return;
        }
        if (song == null ||
            await _downloadQueueDao.findBySongId(entry.songId) != null) {
          return;
        }
        _checkRecovery(generation);
        await _downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: Value(entry.songId),
            status: DownloadStatus.queued,
            addedAt: DateTime.now(),
            format: Value(entry.format),
            quality: Value(entry.bitRate?.toString()),
          ),
        );
        _checkRecovery(generation);
      });
    }
  }

  /// Lists downloads the folder index does not have yet (from before the index,
  /// or after a failed index write), so their deletion is noticed later.
  Future<void> _indexUnlisted(
    DownloadRootIdentity folder,
    List<CachedTracksTableData> present,
    Set<String> indexed,
  ) async {
    final unlisted = [
      for (final entry in present)
        if (folder.keyFor(entry.filePath) case final key?
            when !indexed.contains(folder.lookupKey(key)))
          entry,
    ];
    if (unlisted.isEmpty) return;
    try {
      await _permanentDownloadImportService.indexDownloads(folder, unlisted);
    } on Object catch (error) {
      AppLogger.warning(
        'Download folder index could not be updated: ${error.runtimeType}',
      );
    }
  }

  /// Removes private staging parts and exact, persisted owned parts in the
  /// active user folder.
  ///
  /// SAF transfers never create parts in the user's tree.
  Future<void> _removePartialDownloads(int generation) async {
    try {
      // Read once: a folder change during the walk must not lift the ownership
      // check from a folder that needs it.
      final folder = _readCustomDownloadFolderPath();
      final saf = _isSafRoot(folder);
      final custom = _readCustomDownloadFolderEnabled() && !saf;
      final root = await _permanentPathResolver.resolveRootFor(
        customDownloadFolderEnabled: custom,
        customDownloadFolderPath: folder,
      );
      final ownedPaths = <String>{};
      for (final item in await _downloadQueueDao.watchQueue().first) {
        if (item.finishJournal == null) continue;
        try {
          final journal =
              jsonDecode(item.finishJournal!) as Map<String, dynamic>;
          if (journal['partPath'] case final String path) ownedPaths.add(path);
        } on FormatException {
          // An unreadable journal cannot establish ownership.
        }
      }
      final identity = await DownloadRootIdentity.resolve(root.path);
      final ownedKeys = {
        for (final path in ownedPaths)
          if (identity.keyFor(path) case final key?) identity.lookupKey(key),
      };
      await for (final entity in root.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File || !entity.path.endsWith(downloadPartSuffix)) {
          continue;
        }
        if (custom) {
          final key = identity.keyFor(entity.path);
          final resolved = await entity.resolveSymbolicLinks();
          if (key == null ||
              !ownedKeys.contains(identity.lookupKey(key)) ||
              !p.isWithin(identity.canonicalRoot, resolved)) {
            AppLogger.warning(
              'Leaving an unowned temporary file in the download folder.',
            );
            continue;
          }
        }
        _checkRecovery(generation);
        await tryDeleteFile(entity);
      }
    } on _RecoveryCancelled {
      rethrow;
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Partial download cleanup failed: $error',
      );
    }
  }

  Future<bool> _completeFromCompatibleCache(DownloadQueueTableData item) async {
    final songId = item.songId;
    // A quality change wants a new file, however good the stored one is.
    if (songId == null || item.priority >= replacesDownloadPriority) {
      return false;
    }

    final cached = await _cacheDao.getCachedTrack(songId);
    if (cached == null) {
      return false;
    }

    final bool stored;
    try {
      stored = await _downloadExists(cached.filePath);
    } on FileSystemException catch (error) {
      if (cached.cacheType != CacheType.permanent ||
          !await _refusesOneFileOnly(error)) {
        rethrow;
      }
      // The record and its file stay; only this row fails.
      await _downloadQueueDao.recordFailure(
        item.id,
        DownloadFailureReason.permission,
        detail: _errorDetail(error),
      );
      return true;
    }
    if (!stored) {
      // Stale, not missing, when the iOS path rebase failed this launch, and
      // a download in a user folder may only be away.
      if (!await _cacheDao.attachedDatabase.hasUnverifiedContainerPaths() &&
          (cached.cacheType == CacheType.rolling ||
              _isIOS ||
              await _isInside(await _appAudioIdentity(), cached.filePath))) {
        await _cacheDao.removeCachedTrack(songId);
      }
      return false;
    }

    final song = (await _libraryDao.getSongsByIds(<String>[songId]))
        .firstOrNull;
    if (!isCacheQualityCompatible(
      cached,
      item.quality,
      item.format,
      song: song,
    )) {
      return false;
    }

    if (cached.cacheType == CacheType.permanent) {
      await _downloadQueueDao.remove(item.id);
      AppLogger.info(
        'DownloadService: Completed queued download for $songId from permanent cache.',
      );
      return true;
    }

    if (cached.cacheType == CacheType.rolling) {
      final promoted = await _serializedFinalize(
        () => _promoteToPermanent(songId, job: item),
      );
      if (promoted) {
        await _downloadQueueDao.remove(item.id);
        AppLogger.info(
          'DownloadService: Promoted queued rolling-cached track $songId to permanent.',
        );
        return true;
      }
    }

    return false;
  }

  /// Fetches cover art and lyrics to keep with a download (best-effort). Each
  /// asks its own owner; without one nothing is requested or recorded.
  void _keepExtras(String songId, SongsTableData song) {
    // After dispose the readers belong to a dead owner.
    if (_disposed) return;
    _trackBackgroundTask(_precacheCoverArt(song));
    if (_sourceFor(songId) case final source?) {
      _trackBackgroundTask(
        _prefetchLyrics(songId, song, source).then<void>((_) {}),
      );
    }
  }

  Future<void> _precacheCoverArt(SongsTableData song) async {
    final coverArtId = song.coverArt?.trim();
    if (coverArtId == null || coverArtId.isEmpty) {
      return;
    }
    final source = _sourceFor(coverArtId);
    if (source == null) return;

    try {
      final artUrl = source
          .getCoverArtUrl(id: coverArtId, size: kCoverArtStandardSize)
          .toString();
      await _readCoverArtCacheManager().downloadFile(
        artUrl,
        key: coverArtImageCacheKey(coverArtId, kCoverArtStandardSize),
      );
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'DownloadService: Cover art pre-cache failed for '
        'song=${song.id} coverArt=$coverArtId: $error\n$stackTrace',
      );
    }
    // The cache entry above speeds up the first display; the durable copy
    // serves offline browsing and the system media controls for as long as
    // the download exists.
    // Asked again: the client may have changed while the cache was filled.
    if (_disposed) return;
    if (_sourceFor(coverArtId) case final current?) {
      await _artworkStore.ensure(coverArtId, current);
    }
  }

  DownloadFailureReason _httpFailure(int? code) => switch (code) {
    404 || 410 => DownloadFailureReason.notFound,
    final int code when _isRefusal(code) || code >= 500 =>
      DownloadFailureReason.serverError,
    _ => DownloadFailureReason.unknown,
  };

  /// The server, or a proxy before it, will not send this to this user.
  bool _isRefusal(int? code) => code == 401 || code == 403;

  /// True when this refusal starts a hold that is still to be announced.
  bool _countRefusal() {
    if (++_refusals < _refusalLimit) return false;
    _refusals = _refusalLimit - 1;
    // Stragglers of a hold, or a folder problem that has the say.
    if (_folderProblem != null) return false;
    // Transfers that work are allowed to finish.
    _setFolderProblem(
      DownloadFolderProblem.serverRefused,
      recheck: false,
      cancelTransfers: false,
    );
    if (_refusalAnnounced) return false;
    return _refusalAnnounced = true;
  }

  Future<void> _handleFileFailure(
    DownloadQueueTableData item,
    FileSystemException error, {
    bool providerWrite = false,
  }) async {
    final previous = _folderProblem;
    if (await _holdForFolderFailure(error, providerWrite: providerWrite)) {
      AppLogger.warning(
        'DownloadService: download of ${item.songId} held '
        '(${_holdReason!.name}): ${_errorDetail(error)}',
      );
      await _downloadQueueDao.recordFailure(
        item.id,
        _holdReason!,
        detail: _errorDetail(error),
        status: DownloadStatus.queued,
      );
      if (previous != _folderProblem) await _notifyHeldFailure(_holdReason!);
    } else {
      await _handleFailure(
        item,
        DownloadFailureReason.unknown,
        detail: 'File write failed: ${_errorDetail(error)}',
      );
    }
  }

  Future<void> _notifyHeldFailure(DownloadFailureReason reason) {
    // Announced before the user came back to the app.
    if (_returnCheck && reason == DownloadFailureReason.permission) {
      return Future<void>.value();
    }
    return _notifyHeld((l10n) => downloadFailureMessage(l10n, reason));
  }

  Future<void> _notifyHeld(String Function(AppLocalizations) message) {
    heldNotices++;
    return DownloadNotifier.showFailed(
      readLocalizations: _readLocalizations,
      title: (l10n) => l10n.notificationDownloadHeldTitle,
      reason: message,
    ).catchError((_) {});
  }

  Future<void> _handleFailure(
    DownloadQueueTableData item,
    DownloadFailureReason reason, {
    String? detail,
    bool refused = false,
  }) async {
    // Before the first await: the row's change starts the queue pump.
    final announceHold = refused && _countRefusal();
    // The detail is already redacted; the log is the only place a failure on
    // a phone can be read back from.
    AppLogger.warning(
      'DownloadService: download of ${item.songId} failed: '
      '${reason.name}${detail == null ? '' : ': $detail'}',
    );
    await _downloadQueueDao.writeFinishJournal(item.id, null);
    // A server says "not found" also with a 200 error document. For an id
    // that was joined away meanwhile it says nothing about the song.
    if (!refused) {
      final idNow = await _songIdNow(item);
      if (idNow == null) return;
      if (idNow != item.songId &&
          (reason == DownloadFailureReason.notFound ||
              reason == DownloadFailureReason.notAudio)) {
        await _downloadQueueDao.updateStatus(item.id, DownloadStatus.queued);
        return;
      }
    }
    // A refusal is not retried: a proxy may block an address that keeps asking.
    final retryable =
        !refused &&
        switch (reason) {
          DownloadFailureReason.notFound ||
          DownloadFailureReason.notAudio ||
          DownloadFailureReason.permission ||
          DownloadFailureReason.folderUnavailable ||
          DownloadFailureReason.noSpace => false,
          _ => true,
        };
    if (retryable && !_readIsOnline()) {
      _retryNotBefore.remove(item.id);
      await _downloadQueueDao.recordFailure(
        item.id,
        reason,
        detail: detail,
        status: DownloadStatus.queued,
      );
      return;
    }
    if (retryable && item.retryCount < maxRetries) {
      _retryNotBefore[item.id] = DateTime.now().add(
        Duration(seconds: 5 * (1 << item.retryCount)),
      );
      await _downloadQueueDao.recordFailure(
        item.id,
        reason,
        detail: detail,
        status: DownloadStatus.queued,
      );
      await _downloadQueueDao.markForRetry(item.id);
    } else {
      await _downloadQueueDao.recordFailure(item.id, reason, detail: detail);
      // In the app every failure is said, also the one that starts a hold.
      if (!_disposed) _downloadNotices.add(DownloadNotice.failed(reason));
      if (announceHold) {
        await _notifyHeld((l10n) => l10n.downloadsHoldServerRefused);
      } else if (_folderProblem != DownloadFolderProblem.serverRefused) {
        // Both notices share an id: a song's would replace the hold's.
        songNotices++;
        await DownloadNotifier.showFailed(
          readLocalizations: _readLocalizations,
          reason: (l10n) => downloadFailureMessage(l10n, reason),
        ).catchError((_) {});
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Lyrics backfill
  // ---------------------------------------------------------------------------

  bool _shouldBackfillLyrics(
    ExternalLyricsCacheTableData? cache, {
    bool force = false,
  }) =>
      cache?.instrumental != true &&
      cache?.syncedLyrics?.trim().isNotEmpty != true &&
      (force || !hasRecentLyricsFailure(cache));

  /// Scan all permanently-downloaded tracks and fetch lyrics for any that do
  /// not yet have a cached entry.
  ///
  /// Runs fire-and-forget from [start] and re-arms from
  /// [processQueuedDownloads] when an earlier pass was blocked by a missing
  /// API client or the network policy, and from a timer after LRCLIB cooldown;
  /// completed gates reopen on queue triggers when local gaps remain. Uses the
  /// transfers' rule —
  /// any connection unless the user restricted downloads to Wi-Fi — pauses
  /// while a song's stream load holds new work, skips songs that already
  /// have lyrics or whose empty lookup is less than a week old, and
  /// throttles requests to avoid hammering the server or LrcLib. Never
  /// throws. Returns whether the pass completed.
  Future<bool> _backfillLyricsForDownloadedSongs({required bool force}) async {
    _emitBackfill(phase: BackfillPhase.lyrics, done: 0, total: 0);
    try {
      if (!_backfillReady()) return false;
      final resuming = _lyricsResumePending;
      _lyricsResumePending = false;
      if (!resuming) _visitedLyrics.clear();
      if (!_lrclibClient.isRateLimited) {
        _emitBackfill(blockedReason: BackfillBlockedReason.none);
      }
      // Only songs this pass will work on, so progress is not padded by songs
      // that already have lyrics or a recent miss.
      final downloads = await _cacheDao.getPermanentDownloadMetadata();
      if (!_backfillReady()) return false;
      final permanentIds = {
        for (final song in downloads)
          if (!_visitedLyrics.contains(song.songId) &&
              _shouldBackfillLyrics(song.lyricsCache, force: force) &&
              _ownerOf(song.songId) != null)
            song.songId,
      };
      final songs = await _libraryDao.getSongsByIds(permanentIds);
      _emitBackfill(total: songs.length);
      for (final song in songs) {
        await _waitForPlaybackHold();
        if (!_backfillReady()) return false;
        try {
          if (_visitedLyrics.contains(song.id)) continue;
          if ((await _cacheDao.getCachedTrack(song.id))?.cacheType !=
              CacheType.permanent) {
            continue;
          }
          // Re-check: playback may have cached lyrics since the list was built.
          final existing = await _libraryDao.getExternalLyricsCache(song.id);
          if (!_shouldBackfillLyrics(existing, force: force)) continue;
          if (!_backfillReady()) return false;
          final source = _ownerOf(song.id);
          if (source == null) continue;
          if (_pauseLyricsForCooldown()) return false;
          final resolved = await _prefetchLyrics(
            song.id,
            song,
            source,
            forceSyncedUpgrade: force,
          );
          if (!_backfillReady()) return false;
          if (_pauseLyricsForCooldown()) return false;
          _visitedLyrics.add(song.id);
          if (resolved) {
            _emitBackfill(
              lastResult: (
                lyricsResolved: _backfillProgress.lastResult.lyricsResolved + 1,
                artworkStored: _backfillProgress.lastResult.artworkStored,
              ),
            );
          }
          if (!_backfillReady()) return false;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        } finally {
          _emitBackfill(done: _backfillProgress.done + 1);
        }
      }
      _visitedLyrics.clear();
      _forceLyricsBackfill = false;
      return true;
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Lyrics backfill error: ${error.runtimeType}',
      );
      return false;
    }
  }

  /// Keeps server-keyed artwork for downloaded albums, with a policy-gated
  /// Deezer fallback only after a definitive server miss.
  Future<bool> _backfillArtworkForDownloadedSongs() async {
    _emitBackfill(phase: BackfillPhase.artwork, done: 0, total: 0);
    try {
      if (!_backfillReady()) return false;
      final referenced = await _downloadCoverArtIds();
      if (referenced != null) await _pruneArtwork(referenced);
      final permanentIds = await _cacheDao.getPermanentlyCachedSongIds();
      final covers = <String, SongsTableData>{};
      final songs = await _libraryDao.getSongsByIds(permanentIds);
      if (!_backfillReady()) return false;
      for (final song in songs) {
        if (song.coverArt?.trim() case final id?
            when id.isNotEmpty && _ownerOf(id) != null) {
          covers.putIfAbsent(id, () => song);
        }
        // ponytail: servers without cover IDs need a synthetic key and display lookup before fallback can help them.
      }
      _emitBackfill(total: covers.length);
      for (final MapEntry(key: id, value: song) in covers.entries) {
        await _waitForPlaybackHold();
        if (!_backfillReady()) return false;
        try {
          if (await _artworkStore.fileFor(id) != null) continue;
          if ((await _cacheDao.getCachedTrack(song.id))?.cacheType !=
              CacheType.permanent) {
            continue;
          }
          if (!_backfillReady()) return false;
          final source = _ownerOf(id);
          if (source == null) continue;
          final result = await _artworkStore.ensureWithResult(id, source);
          final stored =
              result == ArtworkEnsureResult.stored ||
              (result == ArtworkEnsureResult.serverMissing &&
                  await _backfillDeezerArtwork(id, song));
          if (!_backfillReady()) return false;
          if (stored) {
            _emitBackfill(
              lastResult: (
                lyricsResolved: _backfillProgress.lastResult.lyricsResolved,
                artworkStored: _backfillProgress.lastResult.artworkStored + 1,
              ),
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        } finally {
          _emitBackfill(done: _backfillProgress.done + 1);
        }
      }
      final remaining = await _downloadCoverArtIds();
      if (remaining != null) await _pruneArtwork(remaining);
      return true;
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Artwork backfill error: ${error.runtimeType}',
      );
      return false;
    }
  }

  Future<bool> _backfillDeezerArtwork(String id, SongsTableData song) async {
    final client = _deezerClient;
    final dio = _deezerDio;
    final album = normalizeMetadata(song.albumName ?? '');
    if (client == null ||
        dio == null ||
        !_readDeezerArtworkAllowed() ||
        album.isEmpty) {
      return false;
    }
    try {
      await _waitForPlaybackHold();
      if (!_backfillReady() || !_readDeezerArtworkAllowed()) return false;
      final tracks = await client.searchTracks(
        '${song.artistName ?? ''} ${song.albumName ?? song.title}',
      );
      final match = pickBestTrackMatch(
        track: TrackMatchQuery(
          title: song.title,
          artist: song.artistName ?? '',
          album: song.albumName,
          durationSeconds: song.duration,
        ),
        candidates: tracks
            .map(
              (track) => TrackMatchCandidate.fromSong(
                Song(
                  id: track.id.toString(),
                  title: track.title,
                  artist: track.artist.name,
                  album: track.album?.title,
                  duration: track.durationSeconds,
                ),
              ),
            )
            .toList(growable: false),
      );
      if (!match.isMatched) return false;
      final selected = tracks.firstWhere(
        (track) => track.id.toString() == match.song!.id,
      );
      final matchedAlbum = normalizeMetadata(selected.album?.title ?? '');
      if (matchedAlbum.isEmpty ||
          trackMatchFieldScore(album, matchedAlbum) <
              kLocalTrackMatcherMinimumFieldScore) {
        return false;
      }
      final url = selected.album?.coverXl ?? selected.album?.coverBig;
      final uri = url == null ? null : Uri.tryParse(url);
      if (uri == null ||
          (uri.scheme != 'https' && uri.scheme != 'http') ||
          uri.host.isEmpty) {
        return false;
      }
      await _waitForPlaybackHold();
      if (!_backfillReady() ||
          !_readDeezerArtworkAllowed() ||
          !_allowsArtworkUri(uri)) {
        return false;
      }
      final response = await dio.getUri<List<int>>(
        uri,
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) return false;
      _reportNetworkUsage?.call(
        category: NetworkUsageCategory.coverArt,
        bytes: bytes.length,
      );
      if (!_backfillReady() ||
          !_readDeezerArtworkAllowed() ||
          !_allowsArtworkUri(uri) ||
          (await _cacheDao.getCachedTrack(song.id))?.cacheType !=
              CacheType.permanent) {
        return false;
      }
      // ponytail: no cover provenance is stored; replace Deezer art with newer server art only after adding provenance.
      return await _artworkStore.storeBytes(id, bytes);
    } on Object catch (error) {
      AppLogger.warning(
        'DownloadService: Deezer cover fallback failed: ${error.runtimeType}',
      );
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Lyrics prefetch
  // ---------------------------------------------------------------------------

  /// Best-effort: fetch and persist lyrics for a downloaded song so they are
  /// available offline. Never throws — a failure here must not fail the
  /// download itself.
  Future<bool> _prefetchLyrics(
    String songId,
    SongsTableData song,
    SubsonicApiClient source, {
    bool forceSyncedUpgrade = false,
  }) async {
    try {
      final previous = await _libraryDao.getExternalLyricsCache(songId);
      final metadata = song.artistName == null || song.title.trim().isEmpty
          ? null
          : (
              artist: song.artistName!,
              title: song.title,
              album: song.albumName,
              durationSeconds: song.duration,
            );
      final resolver = LyricsResolver(
        libraryDao: _libraryDao,
        lrclibClient: _lrclibClient,
        source: source,
        background: true,
        cancelToken: _lyricsCancelToken,
      );
      final useLrclib = _readLyricsAllowed();
      final resolution = await resolver.resolve(
        songId: songId,
        metadata: metadata,
        useLrclib: useLrclib,
        lyricsCacheTtlSeconds: permanentLyricsCacheTtlSeconds,
        cacheServerLyrics: true,
        forceSyncedUpgrade: forceSyncedUpgrade,
      );
      AppLogger.info(
        'DownloadService: Lyrics prefetch resolved ${resolution.source.name} '
        'for $songId',
      );
      // Plain-only lyrics with no synced upgrade possible (LRCLIB off, or no
      // artist/title to search) would otherwise reopen the gate every trigger.
      final plainOnly =
          !resolution.instrumental &&
          (!useLrclib || metadata == null) &&
          !resolution.serverLookupFailed &&
          hasAnyLyrics(resolution.lyrics) &&
          (resolution.source == LyricsSource.serverPlain ||
              resolution.source == LyricsSource.lrclibPlain);
      final alreadyHadPlain =
          plainOnly && previous?.plainLyrics?.trim().isNotEmpty == true;
      if (!resolution.instrumental &&
          (resolution.confirmedMiss ||
              resolution.syncedUpgradeMiss ||
              plainOnly) &&
          (!useLrclib || !_lrclibClient.isRateLimited) &&
          // A miss resolved under a permission that flipped mid-request must
          // not re-arm the backoff the re-enable reset just cleared (#76).
          useLrclib == _readLyricsAllowed()) {
        // Back off empty lookups and unsuccessful synced upgrades for a week,
        // preserving any selected plain lyrics for offline playback.
        final existing = await _libraryDao.getExternalLyricsCache(songId);
        if (existing?.syncedLyrics?.trim().isNotEmpty == true) return true;
        await _libraryDao.upsertExternalLyricsCache(
          songId: songId,
          source: existing?.source ?? resolution.source.name,
          syncedLyrics: existing?.syncedLyrics,
          plainLyrics: existing?.plainLyrics,
          ttlSeconds: existing?.ttlSeconds ?? normalLyricsCacheTtlSeconds,
          failureCount: (previous?.failureCount ?? 0) + 1,
          lastFailedAt: DateTime.now(),
        );
      }
      return !alreadyHadPlain && hasAnyLyrics(resolution.lyrics);
    } on Object catch (e) {
      // Never let a lyrics error abort or surface through the download flow.
      AppLogger.warning(
        'DownloadService: Lyrics prefetch failed for $songId: $e',
      );
      return false;
    }
  }

  Future<void> _normalizePermanentDownloads(int generation) async {
    if (_isSafRoot(_readCustomDownloadFolderPath())) {
      return;
    }
    try {
      final targetDirectory = await _permanentDirectory();
      final customDownloadFolderEnabled = _readCustomDownloadFolderEnabled();
      await _relocatePermanentDownloads(
        targetDirectory: targetDirectory,
        recoveryGeneration: generation,
        customDownloadFolderEnabled: customDownloadFolderEnabled,
        customDownloadFolderPath: _readCustomDownloadFolderPath(),
        // A custom root is user-owned: files already inside it, including
        // adopted ones, keep their names and are never rewritten.
        keepEntriesInsideTarget: customDownloadFolderEnabled,
        // Nor are files in another user folder, kept from when it was away.
        keepEntriesOutsideAppStorage: !_isIOS || !customDownloadFolderEnabled,
        keepServerDeleted: true,
      );
    } on _RecoveryCancelled {
      rethrow;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'DownloadService: Permanent download normalization failed: '
        '$error\n$stackTrace',
      );
    }
  }

  /// Permanent downloads in the user folder Navis is about to stop using: the
  /// active custom folder, and any Android folder documents, except those
  /// inside the new target. The folder is the user's, whether Navis downloaded
  /// a file or adopted it, so those files stay where they are and Navis only
  /// forgets them. The folder's index still names them, so choosing the folder
  /// again adopts them back.
  Future<Set<String>> _songIdsLeftInUserFolder({
    String? targetDirectory,
    String? targetSafTree,
  }) async {
    final currentPath = _readCustomDownloadFolderPath()?.trim();
    final currentFolder =
        _readCustomDownloadFolderEnabled() &&
            currentPath != null &&
            currentPath.isNotEmpty &&
            !_isSafRoot(currentPath)
        ? await DownloadRootIdentity.resolve(currentPath)
        : null;
    final target = targetDirectory == null
        ? null
        : await DownloadRootIdentity.resolve(targetDirectory);
    final leaving = <String>{};
    for (final entry in await _cacheDao.getPermanentEntries()) {
      if (_isSafRoot(entry.filePath)) {
        if (targetSafTree == null ||
            !await _safStorage.isDescendant(
              treeUri: targetSafTree,
              documentUri: entry.filePath,
            )) {
          leaving.add(entry.songId);
        }
      } else if (currentFolder?.keyFor(entry.filePath) != null &&
          (target == null || !await _isInside(target, entry.filePath))) {
        leaving.add(entry.songId);
      }
    }
    return leaving;
  }

  Future<Set<String>> _reachableDownloadsLeftInUserFolder(
    Set<String> songIds,
  ) async {
    if (songIds.isEmpty) return songIds;
    if (!_isSafRoot(_readCustomDownloadFolderPath())) {
      try {
        await _permanentDirectory();
      } on DownloadFolderUnavailableException {
        return <String>{};
      }
    }
    final reachable = <String>{};
    for (final entry in await _cacheDao.getPermanentEntries()) {
      if (!songIds.contains(entry.songId)) continue;
      try {
        if (await _downloadExists(entry.filePath)) reachable.add(entry.songId);
      } on FileSystemException {
        // Keep the record until the user-owned storage is reachable again.
      }
    }
    return reachable;
  }

  Future<DownloadRootIdentity> _appAudioIdentity() async {
    final root = await _permanentPathResolver.resolveDefaultRoot();
    return await DownloadRootIdentity.resolve(root.parent.path);
  }

  /// Whether [path] is inside [folder], through any spelling of either: the
  /// folder chosen again through a link, junction or mapped drive is still
  /// the same folder.
  static Future<bool> _isInside(
    DownloadRootIdentity folder,
    String path,
  ) async {
    if (folder.keyFor(path) != null) return true;
    try {
      return folder.keyFor(await File(path).resolveSymbolicLinks()) != null;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _relocatePermanentDownloadsToSaf(
    String treeUri, {
    Set<String> leaveSongIds = const <String>{},
  }) async {
    final entries = [
      for (final entry in await _cacheDao.getPermanentEntries())
        if (!leaveSongIds.contains(entry.songId)) entry,
    ];
    if (entries.isEmpty) return;
    final songs = await _libraryDao.getSongsByIds(
      entries.map((entry) => entry.songId).toSet(),
    );
    final songsById = <String, SongsTableData>{
      for (final song in songs) song.id: song,
    };
    final oldLocators = <String>[];
    final newLocators = <String>[];
    final movedEntries = <_SafRelocatedPermanentDownload>[];
    final indexEntries =
        <({String relativePath, int fileSize, String songId, String format})>[];
    try {
      for (final entry in entries) {
        if (_isSafRoot(entry.filePath) &&
            await _safStorage.isDescendant(
              treeUri: treeUri,
              documentUri: entry.filePath,
            )) {
          continue;
        }
        File? temporary;
        final source = _isSafRoot(entry.filePath)
            ? (temporary = await _safStorage.materialize(entry.filePath))
            : File(entry.filePath);
        // Keep metadata access asynchronous so storage latency cannot stall UI.
        // ignore: avoid_slow_async_io
        if (!await source.exists()) {
          continue;
        }
        final format = _resolveStoredFormat(
          entry,
          song: songsById[entry.songId],
        );
        final relativePath = _safRelativePathFor(
          songsById[entry.songId] ??
              SongsTableData(
                id: entry.songId,
                title: entry.songId,
                isExternal: false,
                isProvisional: false,
              ),
          format,
        );
        final target = await _safStorage.writeFromFile(
          treeUri: treeUri,
          relativePath: relativePath,
          source: source,
          mimeType: audioMimeTypeFor(format),
          replace: false,
        );
        newLocators.add(target);
        oldLocators.add(entry.filePath);
        // Navis's own downloads already carry identity tags; only the folder
        // index needs entries, written once for the whole move.
        indexEntries.add((
          relativePath: relativePath,
          // The row's size can predate the identity tags.
          fileSize: await source.length(),
          songId: entry.songId,
          format: format,
        ));
        movedEntries.add((entry: entry, locator: target, format: format));
        if (temporary != null) {
          final temporaryFile = temporary;
          await temporaryFile.delete().catchError((_) => temporaryFile);
        }
      }
      await _permanentDownloadImportService.recordDownloadedSafEntries(
        treeUri: treeUri,
        entries: indexEntries,
      );
      await _cacheDao.upsertCachedTracks(<CachedTracksTableCompanion>[
        for (final moved in movedEntries)
          CachedTracksTableCompanion.insert(
            songId: moved.entry.songId,
            filePath: moved.locator,
            storageKind: const Value('androidSaf'),
            fileSize: moved.entry.fileSize,
            format: moved.format,
            bitRate: moved.entry.bitRate == null
                ? const Value.absent()
                : Value(moved.entry.bitRate),
            cacheType: CacheType.permanent,
            downloadStatus: moved.entry.downloadStatus,
            lastAccessedAt: DateTime.now(),
          ),
      ]);
      for (final locator in oldLocators) {
        await _deletePermanentLocator(locator);
      }
    } on Object {
      for (final locator in newLocators) {
        await _safStorage.delete(locator).catchError((_) {});
      }
      rethrow;
    }
  }

  Future<void> _relocatePermanentDownloads({
    required Directory targetDirectory,
    required bool customDownloadFolderEnabled,
    required String? customDownloadFolderPath,
    bool rollbackOnFailure = false,
    bool keepEntriesInsideTarget = false,
    bool keepEntriesOutsideAppStorage = false,
    bool keepServerDeleted = false,
    Set<String> leaveSongIds = const <String>{},
    int? recoveryGeneration,
  }) async {
    // The old root is only a pruning boundary. Requiring it to be writable
    // would prevent leaving an unset, disconnected or permission-denied root.
    final currentPath = _readCustomDownloadFolderPath()?.trim();
    final currentRootDirectory = _readCustomDownloadFolderEnabled()
        ? currentPath == null || currentPath.isEmpty || _isSafRoot(currentPath)
              ? null
              : Directory(currentPath)
        : await _permanentPathResolver.resolveDefaultRoot();
    final appAudio = keepEntriesOutsideAppStorage
        ? await _appAudioIdentity()
        : null;
    final entries = [
      for (final entry in await _cacheDao.getPermanentEntries())
        if (!leaveSongIds.contains(entry.songId) &&
            (appAudio == null || await _isInside(appAudio, entry.filePath)))
          entry,
    ];
    if (entries.isEmpty) {
      return;
    }
    final targetIdentity = keepEntriesInsideTarget
        ? await DownloadRootIdentity.resolve(targetDirectory.path)
        : null;

    final songs = await _libraryDao.getSongsByIds(
      entries.map((entry) => entry.songId).toSet(),
    );
    final songsById = <String, SongsTableData>{
      for (final song in songs) song.id: song,
    };
    final reservedTargetPaths = <String>{};
    final movedEntries = <_RelocatedPermanentDownload>[];
    final safSourcesToDelete = <String>[];

    try {
      for (final entry in entries) {
        _checkRecovery(recoveryGeneration);
        final sourceWasSaf = _isSafRoot(entry.filePath);
        File? materializedSource;
        final sourceFile = sourceWasSaf
            ? (materializedSource = await _safStorage.materialize(
                entry.filePath,
              ))
            : File(entry.filePath);
        // Keep metadata access asynchronous so storage latency cannot stall UI.
        // ignore: avoid_slow_async_io
        if (!await sourceFile.exists()) {
          if (materializedSource != null) {
            try {
              await materializedSource.delete();
            } on FileSystemException {
              // The temporary copy may already have been cleaned up.
            }
          }
          AppLogger.warning(
            'DownloadService: Skipping permanent relocation for ${entry.songId} '
            'because the file is missing: ${entry.filePath}',
          );
          continue;
        }

        if (!sourceWasSaf &&
            targetIdentity != null &&
            await _isInside(targetIdentity, entry.filePath)) {
          reservedTargetPaths.add(entry.filePath);
          continue;
        }
        final song = songsById[entry.songId];
        if (keepServerDeleted && song?.serverDeletedAt != null) {
          // Retained and unmatched downloads keep the name they have: a
          // rename would also rewrite their identity tag and manifest record.
          reservedTargetPaths.add(entry.filePath);
          continue;
        }
        final storedFormat = _resolveStoredFormat(entry, song: song);
        Future<String> pickTarget() => _resolvePermanentPathForEntry(
          songId: entry.songId,
          song: song,
          format: storedFormat,
          existingPath: entry.filePath,
          reservedPaths: reservedTargetPaths,
          customDownloadFolderEnabled: customDownloadFolderEnabled,
          customDownloadFolderPath: customDownloadFolderPath,
        );
        var targetPath = await pickTarget();
        reservedTargetPaths.add(targetPath);
        if (p.equals(entry.filePath, targetPath) ||
            (!sourceWasSaf && await _isSameFile(entry.filePath, targetPath))) {
          // Already in place, possibly named through a linked folder.
          continue;
        }

        final previousParent = sourceWasSaf
            ? null
            : File(entry.filePath).parent;
        Future<bool> place() async {
          if (!sourceWasSaf) {
            return await _movePermanentFileSet(entry.filePath, targetPath);
          }
          await Directory(p.dirname(targetPath)).create(recursive: true);
          return await _copyThroughPartFile(sourceFile, targetPath);
        }

        // A file that came to the picked name stays; a further one is picked.
        while (!await place()) {
          targetPath = await pickTarget();
          reservedTargetPaths.add(targetPath);
        }
        _checkRecovery(recoveryGeneration);
        await _cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: entry.songId,
            filePath: targetPath,
            storageKind: const Value('filesystem'),
            fileSize: entry.fileSize,
            format: storedFormat,
            bitRate: entry.bitRate == null
                ? const Value.absent()
                : Value(entry.bitRate),
            cacheType: CacheType.permanent,
            downloadStatus: entry.downloadStatus,
            lastAccessedAt: DateTime.now(),
          ),
        );
        _checkRecovery(recoveryGeneration);
        await _permanentDownloadImportService.recordDownloaded(
          root: targetDirectory,
          file: File(targetPath),
          songId: entry.songId,
          format: storedFormat,
        );
        movedEntries.add((
          entry: entry,
          storedFormat: storedFormat,
          targetPath: targetPath,
          sourceWasSaf: sourceWasSaf,
        ));
        if (sourceWasSaf) {
          safSourcesToDelete.add(entry.filePath);
        } else if (previousParent != null && currentRootDirectory != null) {
          await pruneEmptyParentDirectories(
            startDirectoryPath: previousParent.path,
            stopAtDirectoryPath: currentRootDirectory.path,
          );
        }
        if (materializedSource != null) {
          try {
            await materializedSource.delete();
          } on FileSystemException {
            // The temporary copy may already have been cleaned up.
          }
        }
      }
      for (final locator in safSourcesToDelete) {
        _checkRecovery(recoveryGeneration);
        await _deletePermanentLocator(locator);
      }
    } on Object {
      if (rollbackOnFailure) {
        await _rollbackRelocatedPermanentDownloads(
          movedEntries,
          currentRootDirectoryPath: currentRootDirectory?.path,
          targetRootDirectoryPath: targetDirectory.path,
        );
      }
      rethrow;
    }
  }

  Future<void> _rollbackRelocatedPermanentDownloads(
    List<_RelocatedPermanentDownload> movedEntries, {
    required String? currentRootDirectoryPath,
    required String targetRootDirectoryPath,
  }) async {
    for (final moved in movedEntries.reversed) {
      if (moved.sourceWasSaf) {
        await deleteFileWithSuffixes(moved.targetPath);
      } else if (!await _movePermanentFileSet(
        moved.targetPath,
        moved.entry.filePath,
      )) {
        // A file took the old name. Both stay, and the record goes on naming
        // the download where it is.
        continue;
      }
      await _cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: moved.entry.songId,
          filePath: moved.entry.filePath,
          storageKind: Value(moved.entry.storageKind),
          fileSize: moved.entry.fileSize,
          format: moved.storedFormat,
          bitRate: moved.entry.bitRate == null
              ? const Value.absent()
              : Value(moved.entry.bitRate),
          cacheType: CacheType.permanent,
          downloadStatus: moved.entry.downloadStatus,
          lastAccessedAt: moved.entry.lastAccessedAt,
        ),
      );
      await pruneEmptyParentDirectories(
        startDirectoryPath: File(moved.targetPath).parent.path,
        stopAtDirectoryPath: targetRootDirectoryPath,
      );
      if (currentRootDirectoryPath != null) {
        await pruneEmptyParentDirectories(
          startDirectoryPath: File(moved.entry.filePath).parent.path,
          stopAtDirectoryPath: currentRootDirectoryPath,
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // File utilities
  // ---------------------------------------------------------------------------

  Future<String> _resolvePermanentPathForEntry({
    required String songId,
    required String format,
    SongsTableData? song,
    String? existingPath,
    Set<String> reservedPaths = const <String>{},
    bool? customDownloadFolderEnabled,
    String? customDownloadFolderPath,
  }) async {
    if (song != null) {
      return await _permanentPathResolver.resolveSongPath(
        song: song,
        extension: format,
        existingPath: existingPath,
        reservedPaths: reservedPaths,
        customDownloadFolderEnabled: customDownloadFolderEnabled,
        customDownloadFolderPath: customDownloadFolderPath,
      );
    }

    final rootDirectory = await _permanentDirectory(
      customDownloadFolderEnabled: customDownloadFolderEnabled,
      customDownloadFolderPath: customDownloadFolderPath,
    );
    return _permanentPathResolver.resolvePathInDirectory(
      rootDirectory: rootDirectory,
      artist: null,
      title: p.basenameWithoutExtension(existingPath ?? songId),
      titleFallback: songId,
      identity: songId,
      extension: format,
      existingPath: existingPath,
      reservedPaths: reservedPaths,
    );
  }

  String _resolveStoredFormat(
    CachedTracksTableData track, {
    SongsTableData? song,
  }) {
    final stored = track.format.trim();
    if (stored.isNotEmpty) {
      return stored;
    }
    final suffix = song?.suffix?.trim();
    if (suffix != null && suffix.isNotEmpty) {
      return suffix;
    }
    final ext = p.extension(track.filePath).replaceFirst('.', '').trim();
    return ext.isEmpty ? 'bin' : ext;
  }

  static Future<bool> _isSameFile(String a, String b) async {
    try {
      // Keep storage latency off the UI isolate.
      // ignore: avoid_slow_async_io
      return await File(a).exists() &&
          // Keep storage latency off the UI isolate.
          // ignore: avoid_slow_async_io
          await File(b).exists() &&
          await FileSystemEntity.identical(a, b);
    } on FileSystemException {
      return false;
    }
  }

  /// False, with nothing moved, when another file is at [targetPath].
  Future<bool> _movePermanentFileSet(
    String sourcePath,
    String targetPath,
  ) async {
    await Directory(p.dirname(targetPath)).create(recursive: true);
    if (!await _moveFile(File(sourcePath), File(targetPath))) return false;
    // The sidecar is Navis' own: a leftover one is replaced.
    await _moveFile(
      File('$sourcePath.mime'),
      File('$targetPath.mime'),
      sidecar: true,
    );
    return true;
  }

  /// False, with both files as they were, when another file is at
  /// [destination]. A [sidecar] may be missing and replaces one already there.
  Future<bool> _moveFile(
    File source,
    File destination, {
    bool sidecar = false,
  }) async {
    // Keep metadata access asynchronous so storage latency cannot stall UI.
    // ignore: avoid_slow_async_io
    if (!await source.exists()) {
      if (sidecar) {
        return true;
      }
      throw FileSystemException('Source file does not exist.', source.path);
    }

    // Keep metadata access asynchronous so storage latency cannot stall UI.
    // ignore: avoid_slow_async_io
    if (await destination.exists()) {
      // The same file reached through another spelling of its folder (a
      // link, junction or mapped drive): deleting the "destination" would
      // delete the only copy. The same spelling needs no file identity.
      if (p.equals(source.path, destination.path) ||
          await _isSameFile(source.path, destination.path)) {
        return true;
      }
      if (!sidecar) return false;
      await destination.delete();
    }

    try {
      await source.rename(destination.path);
    } on FileSystemException {
      if (!await _copyThroughPartFile(source, destination.path)) return false;
      await source.delete();
    }
    return true;
  }

  /// Copies [source] to [destination] through a part file, so a crash or
  /// failure mid-copy never leaves a truncated file at the final path. An
  /// occupied part name is refused, never overwritten. False, leaving it, when
  /// a file is at [destination] by the time the copy is complete.
  static Future<bool> _copyThroughPartFile(
    File source,
    String destination,
  ) async {
    final part = File('$destination$downloadPartSuffix');
    // A part name in a user folder is not proof of ownership: refuse it
    // before the copy can truncate it or the cleanup can remove it.
    // Keep storage latency off the UI isolate.
    // ignore: avoid_slow_async_io
    if (await FileSystemEntity.type(part.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException(
        'The temporary copy name is occupied.',
        part.path,
      );
    }
    try {
      await source.copy(part.path);
      final copied = await renameWithRetry(
        part,
        destination,
        // Keep storage latency off the UI isolate.
        // ignore: avoid_slow_async_io
        isTaken: () => File(destination).exists(),
      );
      if (!copied) await tryDeleteFile(part);
      return copied;
    } on Object {
      await tryDeleteFile(part);
      rethrow;
    }
  }

  Future<Directory> _permanentDirectory({
    bool? customDownloadFolderEnabled,
    String? customDownloadFolderPath,
  }) {
    return _permanentPathResolver.resolveRootFor(
      customDownloadFolderEnabled:
          customDownloadFolderEnabled ?? _readCustomDownloadFolderEnabled(),
      customDownloadFolderPath:
          customDownloadFolderPath ?? _readCustomDownloadFolderPath(),
    );
  }

  static const _safStagingPrefix = '.navis-saf-transfer-';

  Future<File> _resolveDownloadFile(
    SongsTableData song,
    DownloadQueueTableData item,
  ) async {
    if (_isSafRoot(_readCustomDownloadFolderPath())) {
      final temporaryRoot = await _permanentPathResolver.resolveDefaultRoot();
      final identity = sha1.convert(utf8.encode(song.id)).toString();
      final temporary = File(
        p.join(
          temporaryRoot.path,
          '$_safStagingPrefix$identity.${safeFileExtension(_resolveFormat(song, item))}',
        ),
      );
      if (!p.isWithin(temporaryRoot.path, temporary.path)) {
        throw FileSystemException(
          'SAF transfer path escapes its root.',
          temporary.path,
        );
      }
      await temporary.parent.create(recursive: true);
      return temporary;
    }
    final ext = _resolveFormat(song, item);
    final targetPath = await _permanentPathResolver.resolveSongPath(
      song: song,
      extension: ext,
      reservedPaths: _reservedDownloadPaths,
    );
    return File(targetPath);
  }

  bool _isSafRoot(String? value) =>
      _isAndroid && (value?.startsWith('content://') ?? false);

  Future<void> _deletePermanentLocator(String locator) async {
    if (_isSafRoot(locator)) {
      await _safStorage.delete(locator);
      return;
    }
    await deleteFileWithSuffixes(locator);
    final String rootPath;
    try {
      rootPath = await resolveActivePermanentDownloadPath();
    } on DownloadFolderUnavailableException {
      return; // The file was in another folder; there is nothing to prune.
    }
    await pruneEmptyParentDirectories(
      startDirectoryPath: File(locator).parent.path,
      stopAtDirectoryPath: rootPath,
    );
  }

  String _safRelativePathFor(SongsTableData song, String format, {int? copy}) {
    final artist = PermanentDownloadPathResolver.sanitizePathComponent(
      song.artistName,
      fallback: PermanentDownloadPathResolver.unknownArtistDirectory,
    );
    final title = PermanentDownloadPathResolver.sanitizePathComponent(
      song.title,
      fallback: song.id,
    );
    final identity = sha1
        .convert(utf8.encode(song.id))
        .toString()
        .substring(0, 8);
    final tag = copy == null ? identity : '$identity-$copy';
    return '$artist/$title [$tag].${safeFileExtension(format)}';
  }

  Uri _resolveDownloadUri({
    required SubsonicApiClient api,
    required String songId,
    String? quality,
    String? format,
  }) {
    // If no quality/format specified, use download.view (original quality).
    if (quality == null && format == null) {
      return api.downloadUrl(id: songId);
    }
    // Otherwise use stream.view with transcoding params. A transcode has no
    // known length, so progress comes from the expected size. Never ask the
    // server to estimate one: it announces more bytes than it sends and the
    // HTTP client then fails the transfer as cut short.
    final maxBitRate = quality != null ? int.tryParse(quality) : null;
    return api.streamUrl(id: songId, maxBitRate: maxBitRate, format: format);
  }

  /// Resolve the file format/extension for a download item.
  String _resolveFormat(SongsTableData song, DownloadQueueTableData item) {
    if (item.format != null && item.format!.trim().isNotEmpty) {
      return item.format!.trim();
    }
    final suffix = song.suffix?.trim();
    if (suffix != null && suffix.isNotEmpty) return suffix;
    return 'bin';
  }

  int? _resolveBitRate(SongsTableData song, DownloadQueueTableData item) {
    final quality = item.quality?.trim();
    if (quality != null && quality.isNotEmpty) {
      return int.tryParse(quality);
    }
    return song.bitRate;
  }
}

/// Why a claimed download is being cancelled.
enum _CancelReason {
  /// Return the item to the queue (pause, maintenance, stop).
  requeue,

  /// Drop the item (the user cancelled it or cleared the queue).
  remove,
}

/// Whether a response's content type is certainly not audio: a Subsonic error
/// document or web page. Unknown and missing types are allowed through.
bool isNonAudioContentType(String? contentType) {
  final type = contentType?.split(';').first.trim().toLowerCase();
  if (type == null || type.isEmpty) return false;
  return type.startsWith('text/') ||
      type == 'application/json' ||
      type == 'application/xml' ||
      type.endsWith('+xml') ||
      type.endsWith('+json');
}

/// The file format of a transcoded download, from the response's content
/// type: [requested] when the type agrees with it or is unknown, otherwise
/// the format the server actually sent (for example the original file from a
/// server without the requested encoder).
String downloadedFormatFor({
  required String requested,
  required String? contentType,
}) {
  final type = contentType?.split(';').first.trim().toLowerCase();
  final sent = switch (type) {
    'audio/mpeg' || 'audio/mp3' || 'audio/mpeg3' => 'mp3',
    'audio/ogg' ||
    'audio/opus' ||
    'audio/x-opus' ||
    'application/ogg' => requested.toLowerCase() == 'opus' ? 'opus' : 'ogg',
    'audio/mp4' || 'audio/m4a' || 'audio/x-m4a' => 'm4a',
    'audio/aac' || 'audio/aacp' || 'audio/x-aac' => 'aac',
    'audio/flac' || 'audio/x-flac' => 'flac',
    'audio/wav' || 'audio/x-wav' || 'audio/wave' => 'wav',
    _ => null,
  };
  if (sent == null) return requested;
  // An AAC request answered as MP4 is stored as .m4a.
  return sent == requested.toLowerCase() ? requested : sent;
}

/// Whether a download progress update is worth persisting: completion, or at
/// least one percentage point and half a second since the last write.
@visibleForTesting
bool shouldPersistDownloadProgress({
  required double previous,
  required double next,
  Duration sinceLastWrite = const Duration(days: 1),
}) =>
    next >= 1.0 ||
    (next - previous >= 0.01 &&
        (previous < 0 || sinceLastWrite >= const Duration(milliseconds: 500)));
