/// @docImport 'package:navis/src/features/cache/data/rolling_cache_sidecar_downloader.dart';
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/downloads/data/android_saf_storage.dart';
import 'package:navis/src/features/player/data/playback_transport_trace.dart';
import 'package:navis/src/features/player/domain/streaming_quality.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/diagnostics_build_gate.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:path/path.dart' as p;

@immutable
class ResolvedPlaybackMetadata {
  const new({
    this.format,
    this.bitRate,
    this.sampleRate,
    required this.isTranscoded,
  });

  final String? format;
  final int? bitRate;
  final int? sampleRate;
  final bool isTranscoded;
}

@immutable
class ResolvedPlaybackSource {
  const new file({
    required this.songId,
    required this.uri,
    required this.metadata,
    this.cachedFilePath,
  }) : kind = PlaybackSourceKind.file,
       lockCachingStreamUri = null,
       lockCachingAudioSource = null,
       sidecarCacheFilePath = null,
       sidecarStreamUri = null,
       positionOffset = Duration.zero,
       bridgeFormat = null,
       bridgeBitRate = null;

  const new lockCachedStream({
    required this.songId,
    required this.lockCachingStreamUri,
    required this.lockCachingAudioSource,
    required this.cachedFilePath,
    required this.metadata,
  }) : kind = PlaybackSourceKind.lockCachedStream,
       uri = null,
       sidecarCacheFilePath = null,
       sidecarStreamUri = null,
       positionOffset = Duration.zero,
       bridgeFormat = null,
       bridgeBitRate = null;

  const new directStream({
    required this.songId,
    required this.uri,
    required this.metadata,
    this.sidecarCacheFilePath,
    this.sidecarStreamUri,
    this.positionOffset = Duration.zero,
    this.bridgeFormat,
    this.bridgeBitRate,
    this.cachedFilePath,
  }) : kind = PlaybackSourceKind.directStream,
       lockCachingStreamUri = null,
       lockCachingAudioSource = null;

  final PlaybackSourceKind kind;
  final String songId;
  final Uri? uri;
  final Uri? lockCachingStreamUri;
  final ResolvedPlaybackMetadata metadata;

  /// The local file of a [file] source, or of the lock-cache download that
  /// keeps filling beside an Android offset [directStream].
  final String? cachedFilePath;

  /// Desktop rolling-cache target filled by [RollingCacheSidecarDownloader]
  /// while playback uses [uri] directly (media_kit cannot seek lock-cache
  /// proxies reliably).
  final String? sidecarCacheFilePath;

  /// The full, non-offset stream the sidecar downloads when [uri] opens a
  /// transcode at [positionOffset]; null when [uri] already is that stream.
  /// A file that starts at the offset must never be stored as the full song.
  final Uri? sidecarStreamUri;

  /// How far into the song [uri] starts (a `timeOffset` transcode); zero for
  /// every stream that starts at the beginning.
  final Duration positionOffset;

  final String? bridgeFormat;
  final int? bridgeBitRate;
  // ignore: experimental_member_use, reason: LockCachingAudioSource is intentionally surfaced so the audio handler can subscribe to cache completion.
  final LockCachingAudioSource? lockCachingAudioSource;

  bool get isLocal => kind == PlaybackSourceKind.file;

  IndexedAudioSource asAudioSource({dynamic tag}) {
    return switch (kind) {
      PlaybackSourceKind.file => AudioSource.uri(uri!, tag: tag),
      PlaybackSourceKind.directStream => AudioSource.uri(
        uri!,
        tag: tag,
        positionOffset: positionOffset,
      ),
      PlaybackSourceKind.lockCachedStream => lockCachingAudioSource!,
    };
  }

  IndexedAudioSource asClonedAudioSource({dynamic tag}) {
    return switch (kind) {
      PlaybackSourceKind.file => AudioSource.uri(uri!, tag: tag),
      PlaybackSourceKind.directStream => AudioSource.uri(
        uri!,
        tag: tag,
        positionOffset: positionOffset,
      ),
      // A second LockCachingAudioSource cannot share the active deck's cache
      // path: both instances would race to rename the same `.part` file.
      PlaybackSourceKind.lockCachedStream => AudioSource.uri(
        lockCachingStreamUri!,
        tag: tag,
      ),
    };
  }
}

enum PlaybackSourceKind { file, directStream, lockCachedStream }

class PlaybackSourceUnavailableException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

/// No source is available now, but one may be later: playback is offline
/// without a cached copy, or no server session exists yet.
class PlaybackSourceTemporarilyUnavailableException
    extends PlaybackSourceUnavailableException {
  const new(super.message);
}

class PlaybackSourceResolver {
  new({
    required this._cacheDao,
    this._libraryDao,
    required this._rollingCacheManager,
    required this._readApiClient,
    required this._readStreamingQuality,
    required this._readRollingCacheDirectory,
    bool Function()? readCachedPlaybackFirst,
    bool Function()? readPreferAnyCache,
    bool Function()? readCanStream,
    bool Function()? readSupportsLockCaching,
    bool Function()? readUsesSidecarRollingCache,
    bool Function()? readSupportsTranscodeOffset,
    this.transportTrace,
    this.remoteHeaderTimeout = const Duration(seconds: 60),
    this.lockCacheFailureCooldown = const Duration(seconds: 30),
  }) : _readCachedPlaybackFirst = readCachedPlaybackFirst ?? _readFalse,
       _readPreferAnyCache = readPreferAnyCache ?? _readFalse,
       _readCanStream = readCanStream ?? _readTrue,
       _readSupportsLockCaching =
           readSupportsLockCaching ?? _defaultSupportsLockCaching,
       _readUsesSidecarRollingCache = readUsesSidecarRollingCache ?? _readFalse,
       _readSupportsTranscodeOffset = readSupportsTranscodeOffset ?? _readFalse;

  final CacheDao _cacheDao;

  /// True when this launch's iOS container path rebase failed, so a file that
  /// looks missing may only have a stale stored path.
  Future<bool> _pathsUnverified() =>
      _cacheDao.attachedDatabase.hasUnverifiedContainerPaths();
  final LibraryDao? _libraryDao;
  final RollingCacheManager _rollingCacheManager;
  final SubsonicApiClient? Function() _readApiClient;
  final StreamingQuality Function() _readStreamingQuality;
  final Future<Directory> Function() _readRollingCacheDirectory;

  /// The diagnostics trace the audio handler adopts, so a source built here
  /// can report into it (the Ogg cut splice).
  final PlaybackTransportTrace? transportTrace;

  /// How long a remote catalogue song's lock-cache fetch waits for the origin's
  /// response headers (Octo-Fiesta sends none until it holds the whole file).
  /// The player retries a silent request every few seconds; a fetch that
  /// outlasts the origin keeps those retries joined to one request. Matches
  /// `NavisPlaybackTimeouts.remoteLoad` by value, not by wiring.
  final Duration remoteHeaderTimeout;

  /// How long a lock-cache writer fails fast after an origin HTTP error (#670).
  final Duration lockCacheFailureCooldown;
  final bool Function() _readCachedPlaybackFirst;
  final bool Function() _readPreferAnyCache;
  final bool Function() _readCanStream;
  final bool Function() _readSupportsLockCaching;
  final bool Function() _readUsesSidecarRollingCache;
  final bool Function() _readSupportsTranscodeOffset;
  static const AndroidSafStorage _safStorage = AndroidSafStorage();

  /// The files libmpv did not open, as they were then.
  // ponytail: size and time (whole seconds) only; hash if that ever misses.
  final _unopened = <String, (int, DateTime)>{};

  (int, DateTime) _stamp(String path) {
    final stat = File(path).statSync();
    return (stat.size, stat.modified);
  }

  bool _stillUnopened(String path) =>
      _unopened[p.canonicalize(path)] == _stamp(path);

  /// Whether the active server accepts `timeOffset` on `stream.view`.
  bool get supportsTranscodeOffset => _readSupportsTranscodeOffset();

  bool get supportsFastSeeking => _readUsesSidecarRollingCache();

  /// Desktop: the stream of [song], whose local file [unopened] libmpv could not
  /// open. Null when Navis cannot stream now. The file and its cache row stay.
  /// Until the file changes, [resolveForSong] takes a server offset over it.
  Future<ResolvedPlaybackSource?> streamInsteadOf(
    SongsTableData song,
    File unopened,
  ) async {
    _unopened[p.canonicalize(unopened.path)] = _stamp(unopened.path);
    final api = _readApiClient();
    if (api == null || !_readCanStream()) return null;
    final quality = _readStreamingQuality();
    final cacheFile = await _resolveRollingCacheFile(
      song: song,
      quality: quality,
    );
    // A file where the stream would be cached counts as its finished download:
    // a seek or a stall would go back to the damaged one.
    final occupied =
        p.equals(unopened.path, cacheFile.path) &&
        cacheFile.existsSync() &&
        cacheFile.lengthSync() > 0;
    return ResolvedPlaybackSource.directStream(
      songId: song.id,
      uri: _buildStreamUri(api: api, song: song, quality: quality),
      metadata: _resolveStreamingMetadata(song: song, quality: quality),
      sidecarCacheFilePath: occupied ? null : cacheFile.path,
    );
  }

  /// Representation and session identity used to invalidate a seek preview.
  Object get seekPreviewRepresentation {
    final quality = _readStreamingQuality();
    return (quality.format, quality.maxBitRate, _readApiClient());
  }

  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    // Start a server transcode this far into the song (whole seconds). Only
    // used for supported transcodes or a lossless fast-seek bridge.
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    final quality = _readStreamingQuality();
    final streamingMetadata = _resolveStreamingMetadata(
      song: song,
      quality: quality,
    );
    final offsetSeconds = transcodeOffset?.inSeconds ?? 0;
    final bridge =
        fastSeekBridge &&
        supportsFastSeeking &&
        !streamingMetadata.isTranscoded &&
        isLosslessPlaybackFormat(streamingMetadata.format) &&
        offsetSeconds > 0 &&
        supportsTranscodeOffset;
    var cachedTrack = await _cacheDao.getCachedTrack(song.id);
    // Startup maintenance reconciles the cache in bulk, but a file can still
    // disappear while Navis is running (manual cleanup, storage pressure, or
    // filesystem damage). Repair that single stale record immediately before
    // choosing a source so it cannot keep presenting as downloaded/cached.
    var keptMissingDownload = false;
    if (cachedTrack != null && !await _cachedLocatorExists(cachedTrack)) {
      // A failed iOS path rebase leaves stored paths stale, and a download in
      // a user folder may only be away: keep the record, but treat it as
      // unusable for now.
      if (!await _pathsUnverified() &&
          await _rollingCacheManager.mayForget(cachedTrack)) {
        await _cacheDao.removeCachedTrack(song.id);
        AppLogger.info(
          'Removed missing ${cachedTrack.cacheType.name} cache entry for '
          'song=${song.id} during source resolution.',
        );
      } else {
        keptMissingDownload = cachedTrack.cacheType == CacheType.permanent;
      }
      cachedTrack = null;
    }
    final cachePolicy = song.serverDeletedAt != null
        ? null
        : PlaybackCachePolicy(
            cachedPlaybackFirst: _readCachedPlaybackFirst(),
            preferAnyCache: _readPreferAnyCache(),
            canStream: _readCanStream(),
          );
    final acceptsCache =
        cachedTrack != null &&
        (cachePolicy == null
            ? cachedTrack.cacheType == CacheType.permanent &&
                  cachedTrack.downloadStatus == DownloadStatus.complete
            : _shouldUseCachedTrack(
                song: song,
                cachedTrack: cachedTrack,
                quality: quality,
                policy: cachePolicy,
              ));
    // A seek in the stream that stood in for this file must not go back to it.
    final seeksPastUnopened =
        cachedTrack != null &&
        cachePolicy != null &&
        allowStreaming &&
        cachePolicy.canStream &&
        _readApiClient() != null &&
        offsetSeconds > 0 &&
        supportsTranscodeOffset &&
        (bridge || streamingMetadata.isTranscoded) &&
        _stillUnopened(cachedTrack.filePath);
    // Recovery keeps an active bridge; explicit seeks use the complete original.
    if (cachedTrack != null &&
        acceptsCache &&
        !seeksPastUnopened &&
        (!bridge || cachedTrack.cacheType == CacheType.permanent) &&
        await _cachedLocatorExists(cachedTrack)) {
      if (cachePolicy != null) {
        AppLogger.debug(
          'Playback source resolved: song=${song.id} '
          'kind=${PlaybackSourceKind.file.name} path=${cachedTrack.filePath} '
          'qualityLabel=${quality.label} '
          'maxBitRate=${quality.maxBitRate?.toString() ?? 'original'} '
          'format=${quality.format ?? 'original'}',
        );
      }
      // Only rolling entries participate in LRU eviction. Touching downloads
      // needlessly invalidates every cache-derived watcher during queue fill.
      if (cachedTrack.cacheType == CacheType.rolling) {
        await _rollingCacheManager.touchTrack(song.id);
      }
      return ResolvedPlaybackSource.file(
        songId: song.id,
        uri: _cachedLocatorUri(cachedTrack),
        metadata: _resolveCachedTrackMetadata(
          song: song,
          cachedTrack: cachedTrack,
        ),
        cachedFilePath: cachedTrack.filePath,
      );
    }

    if (cachePolicy == null) {
      // Its drive may only be away: queued, the song stays and is passed over.
      if (keptMissingDownload) {
        throw const PlaybackSourceTemporarilyUnavailableException(
          'The downloaded file cannot be reached.',
        );
      }
      if (!await _pathsUnverified()) {
        await _cacheDao.removeCachedTrack(song.id);
        await _libraryDao?.deleteLocalOnlySong(song.id);
      }
      throw const PlaybackSourceUnavailableException(
        'Downloaded file is no longer available.',
      );
    }

    if (cachedTrack != null && !acceptsCache) {
      AppLogger.debug(
        'Skipping cached source for song=${song.id} due to active '
        'streaming quality profile. cacheType=${cachedTrack.cacheType.name} '
        'cacheFormat=${cachedTrack.format} requestedFormat=${quality.format} '
        'requestedBitRate=${quality.maxBitRate}',
      );
    }

    if (!allowStreaming || !cachePolicy.canStream) {
      throw const PlaybackSourceTemporarilyUnavailableException(
        'No cached playback source available while offline.',
      );
    }

    final api = _readApiClient();
    if (api == null) {
      throw const PlaybackSourceTemporarilyUnavailableException(
        'No authenticated Subsonic session available.',
      );
    }
    // Another server's song: nothing may be asked of the connected one.
    if (!song.id.startsWith('local:') && sourceOf(song.id, api: api) == null) {
      throw const PlaybackSourceTemporarilyUnavailableException(
        'Its server is not connected.',
      );
    }

    // An isolated profile can reproduce slow cold restoration without
    // changing the server or storing a credential-bearing stream URL.
    if (diagnosticsBuildEnabled &&
        const bool.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS') &&
        const String.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS_MODE') ==
            'clone' &&
        const String.fromEnvironment('NAVIS_APP_ID_SUFFIX').isNotEmpty) {
      await Future<void>.delayed(
        const Duration(
          milliseconds: int.fromEnvironment(
            'NAVIS_DIAGNOSTICS_STREAM_SOURCE_DELAY_MS',
          ),
        ),
      );
    }
    final streamUri = _buildStreamUri(api: api, song: song, quality: quality);
    final offsetUri = bridge
        ? api.streamUrl(
            id: song.id,
            format: 'opus',
            maxBitRate: 256,
            timeOffsetSeconds: offsetSeconds,
          )
        : offsetSeconds > 0 &&
              streamingMetadata.isTranscoded &&
              supportsTranscodeOffset
        ? _buildStreamUri(
            api: api,
            song: song,
            quality: quality,
            timeOffsetSeconds: offsetSeconds,
          )
        : null;
    final positionOffset = offsetUri == null
        ? Duration.zero
        : Duration(seconds: offsetSeconds);
    // Desktop/media_kit cannot seek LockCachingAudioSource's local proxy.
    // Play via direct HTTPS (Range-seekable) and fill the rolling cache with a
    // sidecar download so seeks stay responsive while caching continues.
    // Every desktop source is a direct stream, so callers that ask for one
    // (seek recovery, crossfade decks, bypassed songs) keep the sidecar too:
    // dropping it would cancel the download already running for the song.
    if (_readUsesSidecarRollingCache()) {
      final cacheFile = await _resolveRollingCacheFile(
        song: song,
        quality: quality,
      );
      AppLogger.debug(
        'Playback source resolved: song=${song.id} '
        'kind=${PlaybackSourceKind.directStream.name} '
        'sidecarCache=${cacheFile.path} '
        'qualityLabel=${quality.label} '
        'maxBitRate=${quality.maxBitRate?.toString() ?? 'original'} '
        'format=${quality.format ?? 'original'}',
      );
      // Never over a file that did not open: it stays as it is, and its path
      // must not pass for a finished download.
      // A missing one leaves the path free for its download.
      final occupied =
          offsetUri != null &&
          cacheFile.existsSync() &&
          cacheFile.lengthSync() > 0 &&
          _stillUnopened(cacheFile.path);
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: offsetUri ?? streamUri,
        metadata: streamingMetadata,
        bridgeFormat: bridge ? 'opus' : null,
        bridgeBitRate: bridge ? 256 : null,
        sidecarCacheFilePath: occupied ? null : cacheFile.path,
        sidecarStreamUri: offsetUri == null || occupied ? null : streamUri,
        positionOffset: positionOffset,
      );
    }

    // The offset stream is linear and partial: it never feeds the rolling
    // cache (the original lock-cache download keeps running beside it, into
    // the same file, which a later seek reloads from once it is complete).
    if (offsetUri != null) {
      final cacheFile = _readSupportsLockCaching()
          ? await _resolveRollingCacheFile(song: song, quality: quality)
          : null;
      AppLogger.debug(
        'Playback source resolved: song=${song.id} '
        'kind=${PlaybackSourceKind.directStream.name} '
        'transcodeOffsetSeconds=$offsetSeconds '
        'qualityLabel=${quality.label}',
      );
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: offsetUri,
        metadata: streamingMetadata,
        positionOffset: positionOffset,
        cachedFilePath: cacheFile?.path,
      );
    }

    final canUseLockCaching = preferLockCaching && _readSupportsLockCaching();
    if (!canUseLockCaching) {
      final reason = !preferLockCaching
          ? 'prefer_lock_disabled'
          : 'runtime_lock_cache_unsupported';
      AppLogger.debug(
        'Playback source resolved: song=${song.id} '
        'kind=${PlaybackSourceKind.directStream.name} '
        'fallback=$reason '
        'qualityLabel=${quality.label} '
        'maxBitRate=${quality.maxBitRate?.toString() ?? 'original'} '
        'format=${quality.format ?? 'original'}',
      );
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: streamUri,
        metadata: streamingMetadata,
      );
    }

    final cacheFile = await _resolveRollingCacheFile(
      song: song,
      quality: quality,
    );

    try {
      // A cut Ogg/Opus transcode is spliced from a second request instead of
      // failing (Android lock cache only; whole-second timeOffset needed).
      final splicesCut =
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          streamingMetadata.isTranscoded &&
          streamingMetadata.format == 'opus' &&
          supportsTranscodeOffset;
      // ignore: experimental_member_use, reason: just_audio exposes rolling stream caching through this experimental source type.
      final lockCachingSource = LockCachingAudioSource(
        streamUri,
        cacheFile: cacheFile,
        failureCooldown: lockCacheFailureCooldown,
        headerTimeout: song.isExternal || isExternalCatalogSource(id: song.id)
            ? remoteHeaderTimeout
            : const Duration(seconds: 15),
        continuationUri: splicesCut
            ? (seconds) => _buildStreamUri(
                api: api,
                song: song,
                quality: quality,
                timeOffsetSeconds: seconds,
              )
            : null,
        onOggSplice: (event) {
          AppLogger.info(
            'Ogg splice: song=${song.id} offset=${event.offsetSeconds} '
            'dropped=${event.droppedPackets} attempt=${event.attempt} '
            'result=${event.result}',
          );
          transportTrace?.record(
            'oggSplice',
            () => <String, Object?>{
              'songId': song.id,
              'timeOffset': event.offsetSeconds,
              'dropped': event.droppedPackets,
              'attempt': event.attempt,
              'result': event.result,
            },
          );
        },
      );

      AppLogger.debug(
        'Playback source resolved: song=${song.id} '
        'kind=${PlaybackSourceKind.lockCachedStream.name} '
        'cache=${cacheFile.path} '
        'qualityLabel=${quality.label} '
        'maxBitRate=${quality.maxBitRate?.toString() ?? 'original'} '
        'format=${quality.format ?? 'original'}',
      );
      return ResolvedPlaybackSource.lockCachedStream(
        songId: song.id,
        lockCachingStreamUri: streamUri,
        lockCachingAudioSource: lockCachingSource,
        cachedFilePath: cacheFile.path,
        metadata: streamingMetadata,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Playback source fallback: song=${song.id} '
        'from=${PlaybackSourceKind.lockCachedStream.name} '
        'to=${PlaybackSourceKind.directStream.name} '
        'reason=${error.runtimeType}. '
        '$error\n$stackTrace',
      );
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: streamUri,
        metadata: streamingMetadata,
      );
    }
  }

  /// A cached file the app reads through a `content:` URI (Android SAF).
  static bool isSafLocator(CachedTracksTableData track) =>
      track.storageKind == 'androidSaf' ||
      track.filePath.startsWith('content://');

  Future<bool> _cachedLocatorExists(CachedTracksTableData track) =>
      isSafLocator(track)
      ? _safStorage.exists(track.filePath)
      // Keep metadata access asynchronous so storage latency cannot stall UI.
      // ignore: avoid_slow_async_io
      : File(track.filePath).exists();

  Uri _cachedLocatorUri(CachedTracksTableData track) => isSafLocator(track)
      ? Uri.parse(track.filePath)
      : File(track.filePath).uri;

  Uri? resolveArtUri(SongsTableData song) {
    final coverArt = song.coverArt;
    if (coverArt == null || coverArt.trim().isEmpty) {
      return null;
    }

    // Every queue row asks: another server's cover must not end the whole load.
    return sourceOf(
      coverArt,
      api: _readApiClient(),
    )?.getCoverArtUrl(id: coverArt, size: 512);
  }

  Future<File> _resolveRollingCacheFile({
    required SongsTableData song,
    required StreamingQuality quality,
  }) async {
    final rootDir = await _readRollingCacheDirectory();
    final rollingDir = Directory(p.join(rootDir.path, 'audio', 'rolling'));
    if (!rollingDir.existsSync()) {
      rollingDir.createSync(recursive: true);
    }

    final metadata = _resolveStreamingMetadata(song: song, quality: quality);
    final normalizedBitRate =
        metadata.isTranscoded && metadata.bitRate != song.bitRate
        ? metadata.bitRate?.toString() ?? 'original'
        : 'original';
    final normalizedFormat =
        _resolveRequestedStreamFormat(song: song, quality: quality) ??
        'original';
    final sourceFormat = _inferSourceFormat(song) ?? 'unknown';
    final qualitySignature =
        '$normalizedBitRate::$normalizedFormat::$sourceFormat';
    final digest = sha1
        .convert(utf8.encode('${song.id}::$qualitySignature'))
        .toString();
    final extension = _songFileExtension(
      song,
      metadata: metadata,
      quality: quality,
    );

    final path = p.join(rollingDir.path, '$digest.$extension');
    if (!p.isWithin(rollingDir.path, path)) {
      throw FileSystemException('Rolling cache path escapes its root.', path);
    }
    return File(path);
  }

  Uri _buildStreamUri({
    required SubsonicApiClient api,
    required SongsTableData song,
    required StreamingQuality quality,
    int? timeOffsetSeconds,
  }) {
    final metadata = _resolveStreamingMetadata(song: song, quality: quality);

    return api.streamUrl(
      timeOffsetSeconds: timeOffsetSeconds,
      id: song.id,
      maxBitRate: metadata.isTranscoded && metadata.bitRate != song.bitRate
          ? metadata.bitRate
          : null,
      format: _resolveRequestedStreamFormat(song: song, quality: quality),
    );
  }

  String? _resolveRequestedStreamFormat({
    required SongsTableData song,
    required StreamingQuality quality,
  }) {
    final requestedFormat = _canonicalAudioFormat(quality.format);
    if (requestedFormat == null) {
      return null;
    }
    final sourceFormat = _inferSourceFormat(song);
    if (sourceFormat == requestedFormat) {
      return null;
    }
    return requestedFormat;
  }

  ResolvedPlaybackMetadata _resolveStreamingMetadata({
    required SongsTableData song,
    required StreamingQuality quality,
  }) {
    final sourceFormat = _inferSourceFormat(song);
    final requestedFormat = _canonicalAudioFormat(quality.format);
    final requestedBitRate = quality.maxBitRate;
    final sourceBitRate = song.bitRate;

    final shouldRequestFormat =
        requestedFormat != null &&
        (sourceFormat == null || sourceFormat != requestedFormat);
    final shouldRequestBitRate =
        requestedBitRate != null &&
        (sourceBitRate == null || sourceBitRate > requestedBitRate);
    final isTranscoded = shouldRequestFormat || shouldRequestBitRate;

    return ResolvedPlaybackMetadata(
      format: _resolveDisplayFormat(
        sourceFormat: sourceFormat,
        requestedFormat: requestedFormat,
        isTranscoded: isTranscoded,
      ),
      bitRate: shouldRequestBitRate ? requestedBitRate : sourceBitRate,
      sampleRate: song.sampleRate,
      isTranscoded: isTranscoded,
    );
  }

  ResolvedPlaybackMetadata _resolveCachedTrackMetadata({
    required SongsTableData song,
    required CachedTracksTableData cachedTrack,
  }) {
    final sourceFormat = _inferSourceFormat(song);
    final cachedFormat = _canonicalAudioFormat(cachedTrack.format);
    final resolvedFormat = cachedFormat == 'transcoded'
        ? null
        : cachedFormat ?? sourceFormat;
    final sourceBitRate = song.bitRate;
    final resolvedBitRate = cachedTrack.bitRate ?? sourceBitRate;
    final isTranscoded =
        cachedTrack.cacheType == CacheType.rolling &&
        ((cachedFormat == 'transcoded') ||
            (sourceFormat != null &&
                resolvedFormat != null &&
                sourceFormat != resolvedFormat) ||
            (sourceBitRate != null &&
                resolvedBitRate != null &&
                resolvedBitRate < sourceBitRate));
    return ResolvedPlaybackMetadata(
      format: resolvedFormat,
      bitRate: resolvedBitRate,
      sampleRate: song.sampleRate,
      isTranscoded: isTranscoded,
    );
  }

  String? _resolveDisplayFormat({
    required String? sourceFormat,
    required String? requestedFormat,
    required bool isTranscoded,
  }) {
    if (!isTranscoded) {
      return sourceFormat;
    }
    if (requestedFormat != null && requestedFormat.isNotEmpty) {
      return requestedFormat;
    }
    if (sourceFormat != null && _isLossyAudioFormat(sourceFormat)) {
      return sourceFormat;
    }
    return null;
  }

  bool _isLossyAudioFormat(String format) {
    return switch (format.toLowerCase()) {
      'mp3' || 'aac' || 'ogg' || 'opus' || 'm4a' || 'vorbis' => true,
      _ => false,
    };
  }

  String? _inferSourceFormat(SongsTableData song) {
    final suffixFormat = _canonicalAudioFormat(song.suffix);
    if (suffixFormat != null) {
      return suffixFormat;
    }

    final contentType = song.contentType?.trim() ?? '';
    if (!contentType.contains('/')) {
      return null;
    }
    final subtype = contentType.split('/').last;
    return _canonicalAudioFormat(subtype);
  }

  String? _canonicalAudioFormat(String? value) {
    final normalized = value?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }

    return switch (normalized) {
      'mpeg' || 'mpga' => 'mp3',
      'x-flac' => 'flac',
      'x-wav' || 'wave' => 'wav',
      'x-aac' || 'aacp' => 'aac',
      _ => normalized,
    };
  }

  String _songFileExtension(
    SongsTableData song, {
    required StreamingQuality quality,
    required ResolvedPlaybackMetadata metadata,
  }) {
    final requestedFormat = quality.format?.trim();
    if (requestedFormat != null && requestedFormat.isNotEmpty) {
      return safeFileExtension(requestedFormat);
    }
    if (metadata.isTranscoded) {
      return safeFileExtension(metadata.format);
    }

    final suffix = song.suffix?.trim();
    if (suffix != null && suffix.isNotEmpty) {
      return safeFileExtension(suffix);
    }

    final contentType = song.contentType?.trim() ?? '';
    if (contentType.contains('/')) {
      final inferred = contentType.substring(contentType.indexOf('/') + 1);
      if (inferred.isNotEmpty) {
        return safeFileExtension(inferred);
      }
    }

    return 'bin';
  }

  bool _shouldUseCachedTrack({
    required SongsTableData song,
    required CachedTracksTableData cachedTrack,
    required StreamingQuality quality,
    required PlaybackCachePolicy policy,
  }) {
    if (cachedTrack.downloadStatus != DownloadStatus.complete) {
      return false;
    }
    if (cachedTrack.cacheType == CacheType.permanent ||
        policy.cachedPlaybackFirst ||
        policy.preferAnyCache ||
        !policy.canStream) {
      return true;
    }

    final cachedMetadata = _resolveCachedTrackMetadata(
      song: song,
      cachedTrack: cachedTrack,
    );
    final streamingMetadata = _resolveStreamingMetadata(
      song: song,
      quality: quality,
    );
    return _metadataMatchesActiveProfile(
      cachedMetadata: cachedMetadata,
      streamingMetadata: streamingMetadata,
    );
  }

  bool _metadataMatchesActiveProfile({
    required ResolvedPlaybackMetadata cachedMetadata,
    required ResolvedPlaybackMetadata streamingMetadata,
  }) {
    final cachedFormat = _canonicalAudioFormat(cachedMetadata.format);
    final streamingFormat = _canonicalAudioFormat(streamingMetadata.format);
    if (cachedFormat != streamingFormat) {
      return false;
    }

    return cachedMetadata.bitRate == streamingMetadata.bitRate;
  }
}

@immutable
class PlaybackCachePolicy {
  const new({
    required this.cachedPlaybackFirst,
    required this.preferAnyCache,
    required this.canStream,
  });

  final bool cachedPlaybackFirst;
  final bool preferAnyCache;
  final bool canStream;
}

bool _readFalse() => false;

bool _readTrue() => true;

bool _defaultSupportsLockCaching() => !kIsWeb;

/// Whether [format] identifies a lossless original eligible for fast seeking.
bool isLosslessPlaybackFormat(String? format) => const {
  'flac',
  'aif',
  'wav',
  'aiff',
  'ape',
  'wv',
  'dsf',
}.contains(format?.trim().toLowerCase());
