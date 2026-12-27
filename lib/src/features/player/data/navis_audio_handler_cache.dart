part of 'navis_audio_handler.dart';

/// Unchanged probe results after which the trailing probe stops.
const _cachedExtentMaxUnchanged = 5;

/// How long a next-song warm that ended without a file waits before the next
/// attempt, so a failing server is not asked on every position tick.
@visibleForTesting
Duration sidecarChainRetryDelay = const Duration(seconds: 30);

/// How long the full download of a song waits after its prefetch was
/// answered. // ponytail: measured: a request within ~2 s of the first byte
/// makes Octo-Fiesta fetch the song again, cached by 20 s; tune from traces.
@visibleForTesting
Duration remoteSettleDelay = const Duration(seconds: 20);

/// How long a desktop navigation waits after a cold song's first sidecar chunk
/// before opening its URL: mpv's own request within ~2 s of the origin's first
/// answer makes Octo-Fiesta fetch the song again (152aa D4: 28 s, 0 bytes).
/// 153c1b: the two answers slower than 5 s were the inline swap returning
/// false on a replaced queue entry (fixed), not the guard; the one guard-path
/// sample was fast, so the guard stays.
/// // ponytail: unmeasured on real hardware; tune from traces.
@visibleForTesting
Duration desktopRefetchGuard = const Duration(seconds: 3);

/// The single in-flight prefetch of the next cold remote song.
class _RemotePrefetch {
  _RemotePrefetch(this.songId, this.client);
  final String songId;
  final HttpClient client;
  final Stopwatch age = Stopwatch()..start();
  String? outcome;
  bool get done => outcome != null;
}

extension _NavisCache on NavisAudioHandler {
  /// The song that plays after [currentSongId], in play order (shuffled
  /// when shuffle is on). Repeat One replays the current song, so there is
  /// nothing further to warm; Repeat All wraps to the first song.
  String? _rollingCacheNextSongId(String? currentSongId) {
    final ids = _logicalQueueIds;
    final index = _logicalCurrentIndex;
    if (index == null ||
        index < 0 ||
        index >= ids.length ||
        ids[index] != currentSongId) {
      return null;
    }
    if (_desiredLoopMode == LoopMode.one) return currentSongId;
    if (index + 1 < ids.length) return ids[index + 1];
    return _desiredLoopMode == LoopMode.all ? ids.first : null;
  }

  /// Android only (desktop starts none, #681). Starts the prefetch of the next
  /// cold remote song (a first-byte warm, so
  /// the origin has fetched it before anything plays it; a song with a
  /// lock-cache source on Android is fetched by that source instead) when
  /// none is in flight, the gates are open and the song was not tried yet. A
  /// started prefetch is never cancelled: the server keeps fetching after a
  /// disconnect and does not de-duplicate, so only [disposeHandler] closes it.
  void _maybeStartRemotePrefetch(MediaItem current) {
    final running = _remotePrefetch;
    if (running != null && !running.done) return;
    // Desktop does no warm (#681): the sidecar download is the one fetch.
    if (_isDesktopRuntime ||
        _disposeHandlerStarted ||
        !_requestedPlaying ||
        _radioStation != null ||
        _isLoading ||
        _pendingLogicalQueueSongIds != null ||
        !_readRuntimeSettings().nextSongPrefetchAllowed) {
      return;
    }
    var target = _rollingCacheNextSongId(current.id);
    if (target == current.id) {
      // Repeat One: a manual next still goes to the song after the current.
      final ids = _logicalQueueIds;
      final index = _logicalCurrentIndex;
      target = index != null && index + 1 < ids.length ? ids[index + 1] : null;
    }
    if (target == null || _remotePrefetched.contains(target)) return;
    // Android: the next song's own lock-cache fetch is the prefetch (started
    // by `_startLockCacheWarm`, joined by the player's load and by navigation),
    // so the server is asked once. A separate request would be a second fetch.
    final file = _nextQueuedItem(target)?.extras?['cachedFilePath'];
    if (_lockCacheSources[file] != null) return;
    final uri = _coldRemoteUriAt(
      _queueItems.indexWhere((item) => item.id == target),
      target,
    );
    if (uri == null) return;
    final songId = target;
    final prefetch = _RemotePrefetch(songId, HttpClient());
    _remotePrefetch = prefetch;
    unawaited(
      _warmRemoteStream(
        uri,
        songId: songId,
        trigger: 'prefetch',
        stillWanted: () => !_disposeHandlerStarted,
        client: prefetch.client,
      ).then<void>((outcome) {
        prefetch.outcome = outcome;
        if (outcome == 'superseded') return;
        _remotePrefetched.add(songId);
        // A timeout is no end of the origin's fetch: it is probably still
        // running, so the full download holds off as after an answer.
        if ((outcome == 'answered' || outcome == 'timeout') &&
            !_disposeHandlerStarted) {
          _remoteSettling[songId] = Timer(remoteSettleDelay, () {
            _remoteSettling.remove(songId);
            _syncSidecarChain();
          });
        }
        _syncSidecarChain();
      }),
    );
  }

  /// Whether the full download of [songId] waits for its prefetch: in flight,
  /// or answered less than [remoteSettleDelay] ago.
  bool _remoteFullDownloadHeld(String songId) {
    final prefetch = _remotePrefetch;
    return (prefetch != null && prefetch.songId == songId && !prefetch.done) ||
        _remoteSettling.containsKey(songId);
  }

  /// Closes the prefetch connection and drops the settle timers.
  void _disposeRemotePrefetch() {
    _remotePrefetch?.client.close(force: true);
    for (final timer in _remoteSettling.values) {
      timer.cancel();
    }
    _remoteSettling.clear();
  }

  /// The songs after [currentSongId] whose lock-cache downloads are not stale:
  /// the next three in play order, wrapping under Repeat All. The player
  /// prepares ahead as far as its buffer budget (180 s, 32 MB) reaches, so
  /// short songs can be three items ahead, and a fetch it started for one of
  /// them must not be dropped at a track change: its retry would make the
  /// origin fetch again. A user Repeat One has no song ahead.
  Set<String> _lockCacheAheadSongIds(String? currentSongId) {
    final ids = _logicalQueueIds;
    final index = _logicalCurrentIndex;
    if (_desiredLoopMode == LoopMode.one ||
        index == null ||
        index < 0 ||
        index >= ids.length ||
        ids[index] != currentSongId) {
      return const {};
    }
    return <String>{
      for (var ahead = 1; ahead <= 3; ahead++)
        if (index + ahead < ids.length)
          ids[index + ahead]
        else if (_desiredLoopMode == LoopMode.all)
          ids[(index + ahead) % ids.length],
    };
  }

  /// Stops lock-cache downloads of songs other than the current, the
  /// navigation target and the next few ones. Such a download otherwise runs
  /// to completion after the player has moved on and, on a slow link, starves
  /// the song now playing (its first load timed out behind a skipped song's
  /// download). The partial file is discarded; the song downloads again if it
  /// is played again.
  void _cancelStaleLockCacheDownloads(String? currentSongId) {
    if (_lockCacheSources.isEmpty) return;
    // A re-publish of the current item during a navigation wait must not
    // abort the target's fetch.
    final keep = {..._lockCacheAheadSongIds(currentSongId), ?_loadingSongId};
    for (final entry in _lockCacheSources.entries.toList()) {
      final songId = entry.value.songId;
      if (songId == currentSongId || keep.contains(songId)) continue;
      final activity = _rollingCacheActivities[entry.key];
      if (activity == null || (activity.progress ?? 0) >= 0.999) continue;
      unawaited(entry.value.source.cancelDownload());
      _completeRollingCacheActivity(entry.key);
    }
  }

  void _rememberSidecarSong(SongsTableData song, String path, Uri? streamUri) {
    _sidecarSongsById[song.id] = song;
    if (streamUri != null) _sidecarStreamUris[path] = streamUri;
  }

  void _resumeLockCacheDownloads() {
    for (final entry in _lockCacheSources.values) {
      entry.source.resumeDownload();
    }
  }

  /// The lock-cache source of the published current song, which keeps its
  /// range fetches after its own registry entry is gone (download complete).
  /// Looked up by the published item, not the native index, which can move
  /// ahead of it.
  // ignore: experimental_member_use, reason: as above.
  LockCachingAudioSource? _playerCurrentSource() {
    final id = _currentMediaItem?.id;
    final index = _queueItems.indexWhere((item) => item.id == id);
    final source = index < 0 ? null : _player.sequence.elementAtOrNull(index);
    return _lockCacheSourceOf(source);
  }

  /// The queued item that plays next, if it is [nextId] and is listed. Its
  /// download is found by its cache file, never by the song id: the id also
  /// matches another quality (an earlier queue, a second occurrence).
  MediaItem? _nextQueuedItem(String nextId) {
    final index = _logicalCurrentIndex;
    if (index == null) return null;
    final at =
        (index + 1 < _logicalQueueIds.length ? index + 1 : 0) -
        _deferredHead.length;
    final item = at < 0 ? null : _queueItems.elementAtOrNull(at);
    return item?.id == nextId ? item : null;
  }

  /// The cache file of [item] that this platform's downloader writes.
  String? _downloadPathOf(MediaItem? item) =>
      item?.extras?[_isDesktopRuntime
              ? 'sidecarCacheFilePath'
              : 'cachedFilePath']
          as String?;

  /// Whether the file queued for [songId] is complete. A song that is not the
  /// current one, or has no file yet, counts with any finished file.
  bool _cacheCompleted(String songId) {
    final item = _currentMediaItem;
    final path = item?.id == songId ? (item?.extras?['cachedFilePath']) : null;
    return _completedCacheFiles.any(
      (done) => done.$1 == songId && (path == null || done.$2 == path),
    );
  }

  void _syncLockCacheDownloadPriority() {
    final current = _currentMediaItem;
    final rangePlaying =
        defaultTargetPlatform == TargetPlatform.android &&
        !_disposeHandlerStarted &&
        _requestedPlaying &&
        current?.extras?['sourceKind'] ==
            PlaybackSourceKind.lockCachedStream.name &&
        _player.bufferedPosition - _player.position <
            const Duration(seconds: 30) &&
        _playerCurrentSource()?.hasActiveRangeFetch == true;
    // The kept downloads ahead too: left running they starve the range fetch
    // that the cancel of stale ones exists to protect.
    final yielding = rangePlaying
        ? {current?.id, ..._lockCacheAheadSongIds(current?.id)}
        : const <String?>{};
    for (final entry in _lockCacheSources.values) {
      if (yielding.contains(entry.songId)) {
        entry.source.pauseDownload();
      } else {
        entry.source.resumeDownload();
      }
    }
  }

  void _syncBridgeDownloadPriority() {
    _syncLockCacheDownloadPriority();
    final buffering =
        _player.processingState == ProcessingState.loading ||
        _player.processingState == ProcessingState.buffering;
    if (_currentMediaItem?.extras?['bridgeFormat'] != null &&
        !(_isDesktopRuntime && _warmMuted) &&
        _requestedPlaying &&
        buffering &&
        _sidecarDownloader.activeSongId == _currentMediaItem?.id) {
      _sidecarDownloader.pause();
    } else {
      _sidecarDownloader.resume();
    }
  }

  void _syncSidecarRollingCache(MediaItem? item) {
    // A remote deck plays the server stream: no file swap, no sidecar.
    if (_remoteDeck) return _syncSidecarChain();
    if (item?.extras?['bridgeFormat'] == null) _sidecarDownloader.resume();
    if (!_isDesktopRuntime || _radioStation != null) {
      unawaited(_sidecarDownloader.cancel());
      _syncSidecarChain();
      return;
    }
    if (item == null) {
      unawaited(_sidecarDownloader.cancel());
      return;
    }
    final sidecarPath = item.extras?['sidecarCacheFilePath'] as String?;
    // The provisional item of a reload (no source resolved yet) must not
    // cancel the download of the very song being reloaded: restarting it
    // wastes the bytes already fetched.
    if ((sidecarPath == null || sidecarPath.isEmpty) &&
        item.extras?['sourceKind'] == null &&
        _sidecarDownloader.activeSongId == item.id) {
      return;
    }
    final song = _sidecarSongsById[item.id];
    final streamUri = _sidecarStreamUris[sidecarPath];
    // A re-published current song (queue edit, like) whose file is complete
    // must leave the next song's running warm alone.
    final active = _sidecarDownloader.activeSongId;
    final warmsNext =
        active != null &&
        active != item.id &&
        active == _rollingCacheNextSongId(item.id);
    // A navigation waits on its target's download: leaving the old song
    // (re-published as current by a premature departure) never displaces it.
    final waitedOn =
        active != null && active != item.id && active == _loadingSongId;
    if (sidecarPath == null ||
        sidecarPath.isEmpty ||
        song == null ||
        streamUri == null) {
      if (!warmsNext && !waitedOn) {
        _sidecarChainKey = null;
        unawaited(_sidecarDownloader.cancel());
      }
      _syncSidecarChain();
      return;
    }
    // A complete file counts as complete whatever the item's source kind (a
    // reload from that file keeps the sidecar path): it never refills, so the
    // next song's warm and the chain pair stay.
    if (_sidecarFileComplete(sidecarPath)) {
      _completedCacheFiles.add((item.id, sidecarPath));
      // A same-song download at another path (quality switch) is stale.
      if (_sidecarDownloader.activeSongId == item.id &&
          _sidecarDownloader.activeCacheFilePath != sidecarPath) {
        unawaited(_sidecarDownloader.cancel());
      }
    } else {
      _completedCacheFiles.removeWhere((done) => done.$1 == item.id);
      if (!waitedOn) {
        // Refilling the current song cancels its warm without a failure
        // backoff.
        _sidecarChainKey = null;
        _sidecarChainRetry = null;
        _startSidecarDownload(item, song, streamUri, sidecarPath);
      }
    }
    _syncBridgeDownloadPriority();
    _syncSidecarChain();
  }

  void _startSidecarDownload(
    MediaItem item,
    SongsTableData song,
    Uri streamUri,
    String sidecarPath,
  ) {
    unawaited(
      _sidecarDownloader.start(
        songId: song.id,
        uri: streamUri,
        cacheFilePath: sidecarPath,
        isTranscoded: item.extras?['transcodingApplied'] as bool? ?? false,
        onProgress: (progress) {
          _updateRollingCacheActivity(
            sidecarPath,
            RollingCacheActivity(
              status: RollingCacheActivityStatus.caching,
              songId: song.id,
              progress: progress.clamp(0, 1),
            ),
          );
        },
        onComplete: (cacheFile) async {
          _completedCacheFiles.add((song.id, sidecarPath));
          await _registerRollingCacheTrack(
            song: song,
            resolvedSource: ResolvedPlaybackSource.directStream(
              songId: song.id,
              uri: streamUri,
              metadata: ResolvedPlaybackMetadata(
                format: item.extras?['resolvedFormat'] as String?,
                bitRate: item.extras?['resolvedBitRate'] as int?,
                sampleRate: item.extras?['resolvedSampleRate'] as int?,
                isTranscoded:
                    item.extras?['transcodingApplied'] as bool? ?? false,
              ),
              sidecarCacheFilePath: sidecarPath,
            ),
            cacheFilePath: cacheFile.path,
          );
          _fileSwapPending.add(song.id);
          _repairDepartedOffsetEntries();
          _syncSidecarChain();
        },
        onTerminated: () {
          _completeRollingCacheActivity(sidecarPath);
          // A warm that ended without a file is retried, but not at once.
          final key = _sidecarChainKey;
          if (key != null &&
              key.endsWith('>$sidecarPath') &&
              !_sidecarFileComplete(sidecarPath)) {
            _sidecarChainKey = null;
            if (key.startsWith('${_currentMediaItem?.id}>')) {
              _sidecarChainRetry = (
                sidecarPath,
                DateTime.now().add(sidecarChainRetryDelay),
              );
            }
          }
        },
      ),
    );
  }

  /// Warms the song that plays next once the current song is on disk (so the
  /// two never compete), and cancels a warm that is no longer the next song
  /// after a skip, queue edit or shuffle. Desktop uses the one sidecar
  /// downloader; Android starts the download of the next song's own
  /// lock-cache source, which ExoPlayer later joins instead of restarting.
  /// Called on every track change, queue edit, download completion and
  /// position tick; the key makes each current-to-next pair start once.
  void _syncSidecarChain() {
    // A position tick during disposal must not restart a cancelled warm.
    if (_disposeHandlerStarted) return;
    if (_remoteDeck) {
      // A warm started before the output switch must not finish into a swap.
      if (_isDesktopRuntime) {
        _sidecarChainKey = null;
        unawaited(_sidecarDownloader.cancel());
      } else {
        _cancelLockCacheWarm();
      }
      return;
    }
    if (_radioStation != null) {
      _cancelLockCacheWarm();
      return;
    }
    final desktop = _isDesktopRuntime;
    final current = _currentMediaItem;
    // The player already moved on but the hand-over to its new song has not
    // run: the published current song reads as having no next song and would
    // cancel the very warm that is about to become current. Publishing the
    // new song syncs again.
    if (_resolveCurrentQueueMetadata().mediaItem?.id != current?.id) return;
    final nextId = _rollingCacheNextSongId(current?.id);
    if (current != null) _maybeStartRemotePrefetch(current);
    if (!desktop) _pruneEndedLockCacheWarm();
    final next = nextId == null ? null : _nextQueuedItem(nextId);
    final nextPath = _downloadPathOf(next);
    final active = desktop
        ? _sidecarDownloader.activeSongId
        : _lockCacheWarm?.songId;
    final activePath = desktop
        ? _sidecarDownloader.activeCacheFilePath
        : _lockCacheWarm?.path;
    // The current song keeps a download while its entry names no file (an
    // offset stream, a reload). A next song keeps one only until its entry is
    // listed with a source.
    final currentPath = _downloadPathOf(current);
    final isCurrents =
        active == current?.id &&
        (currentPath == null || currentPath == activePath);
    final isNexts =
        active == nextId &&
        (next?.extras?['sourceKind'] == null || nextPath == activePath);
    // A next-song warm is running (the current song's own download is not
    // ours to stop). It ends when its file stopped being next or the gate
    // closed (setting turned off, or the link became cellular or metered).
    if (active != null &&
        !isCurrents &&
        !(desktop && active == _loadingSongId) &&
        (!isNexts || !_readRuntimeSettings().nextSongPrefetchAllowed)) {
      if (desktop) {
        _sidecarChainKey = null;
        unawaited(_sidecarDownloader.cancel());
      } else {
        _cancelLockCacheWarm();
      }
    }
    if (current == null ||
        nextId == null ||
        nextPath == null ||
        nextId == current.id ||
        (desktop ? _sidecarDownloader.activeSongId : _lockCacheWarm?.songId) ==
            nextId) {
      return;
    }
    final key = '${current.id}>$nextPath';
    if (_sidecarChainKey == key) return;
    final retry = _sidecarChainRetry;
    if (retry != null &&
        retry.$1 == nextPath &&
        DateTime.now().isBefore(retry.$2)) {
      return;
    }
    final warm =
        current.extras?['sourceKind'] == PlaybackSourceKind.file.name ||
        _cacheCompleted(current.id) ||
        _lockCacheFileComplete(current);
    if (!warm || !_readRuntimeSettings().nextSongPrefetchAllowed) return;
    // The server must hold the song before the full download asks for it.
    if (_remoteFullDownloadHeld(nextId)) return;
    if (!desktop) {
      _startLockCacheWarm(nextId, nextPath, key);
      return;
    }
    final song = _sidecarSongsById[nextId];
    final uri = _sidecarStreamUris[nextPath];
    if (next == null || song == null || uri == null) return;
    _startSidecarDownload(next, song, uri, nextPath);
    // Remember the pair only once the download claimed the file (or it is
    // already there); otherwise the next tick tries again.
    if (_sidecarDownloader.activeCacheFilePath == nextPath ||
        _sidecarFileComplete(nextPath)) {
      _sidecarChainKey = key;
    }
  }

  /// Whether the sidecar cache file at [path] is on disk and not empty.
  bool _sidecarFileComplete(String path) {
    final file = File(path);
    return file.existsSync() && file.lengthSync() > 0;
  }

  /// Whether the current lock-cached song's final cache file is on disk (the
  /// `.part` file is a different path), e.g. after returning to a finished song.
  bool _lockCacheFileComplete(MediaItem item) {
    if (item.extras?['sourceKind'] !=
        PlaybackSourceKind.lockCachedStream.name) {
      return false;
    }
    final path = item.extras?['cachedFilePath'] as String?;
    return path != null && path.isNotEmpty && File(path).existsSync();
  }

  /// Android: stops the next-song warm, if any, and forgets its pair.
  void _cancelLockCacheWarm() {
    final warm = _lockCacheWarm;
    if (warm == null) return;
    _lockCacheWarm = null;
    _sidecarChainKey = null;
    final source = _lockCacheSources[warm.path]?.source;
    if (source == null) return;
    unawaited(source.cancelDownload());
    _completeRollingCacheActivity(warm.path);
  }

  /// A warm whose download ended without finishing (its source is still
  /// registered) failed: free the slot and retry the file after the delay.
  void _pruneEndedLockCacheWarm() {
    final warm = _lockCacheWarm;
    // `isDownloading` is still false while `prefetch()` starts.
    if (warm == null || _lockCacheWarmStart != null) return;
    final source = _lockCacheSources[warm.path]?.source;
    if (source != null && source.isDownloading) return;
    _lockCacheWarm = null;
    final key = _sidecarChainKey;
    if (source != null && key != null && key.endsWith('>${warm.path}')) {
      _completeRollingCacheActivity(warm.path);
      _sidecarChainKey = null;
      if (key.startsWith('${_currentMediaItem?.id}>')) {
        _sidecarChainRetry = (
          warm.path,
          DateTime.now().add(sidecarChainRetryDelay),
        );
      }
    }
  }

  /// Android: starts the next song's existing lock-cache source downloading,
  /// without a response (no replay buffer holds the body). The player's later
  /// request for that song joins the running download. Never a second source
  /// on the same partial file; no source (downloaded, cached, deferred tail)
  /// is no warm.
  void _startLockCacheWarm(String nextId, String path, String key) {
    final source = _lockCacheSources[path]?.source;
    if (source == null) return;
    _sidecarChainKey = key;
    _lockCacheWarm = (songId: nextId, path: path);
    // A cancelled warm can settle after the next one started.
    final start = _lockCacheWarmStart = Object();
    unawaited(
      source
          .prefetch()
          .catchError((Object error) {
            AppLogger.debug('Next-song warm of $nextId ended: $error');
          })
          .whenComplete(() {
            if (!identical(_lockCacheWarmStart, start)) return;
            _lockCacheWarmStart = null;
            _pruneEndedLockCacheWarm();
          }),
    );
  }

  /// The song before [currentSongId] in play order (Repeat All wraps).
  String? _rollingCachePreviousSongId(String? currentSongId) {
    final ids = _logicalQueueIds;
    final index = _logicalCurrentIndex;
    if (index == null ||
        index < 0 ||
        index >= ids.length ||
        ids[index] != currentSongId) {
      return null;
    }
    if (index > 0) return ids[index - 1];
    return _desiredLoopMode == LoopMode.all ? ids.last : null;
  }

  /// The previous, current and next song ids (canonical) that eviction must
  /// keep: the song just left is where Back and a pending swap land (#692).
  Set<String> _rollingCacheKeepSongIds() {
    final currentId = _currentMediaItem?.id;
    return <String>{
      for (final id in [
        currentId,
        _rollingCacheNextSongId(currentId),
        _rollingCachePreviousSongId(currentId),
      ])
        if (id != null) _canonicalSongId(id),
    };
  }

  void _observeLockCachingSource({
    required SongsTableData song,
    required ResolvedPlaybackSource resolvedSource,
    // ignore: experimental_member_use, reason: LockCachingAudioSource is the intended just_audio cache primitive for rolling cache playback.
    required LockCachingAudioSource source,
    required String cacheFilePath,
  }) {
    if (_cacheProgressSubscriptions.containsKey(cacheFilePath)) {
      return;
    }
    _lockCacheSources[cacheFilePath] = (songId: song.id, source: source);
    // A finished download whose file is later evicted downloads again through
    // this same source: register it again, so the stale-download cancel, the
    // priority pause and the rolling-cache completion apply to it too.
    source.onDownloadStart = () {
      if (!_disposeHandlerStarted) {
        _observeLockCachingSource(
          song: song,
          resolvedSource: resolvedSource,
          source: source,
          cacheFilePath: cacheFilePath,
        );
      }
    };

    late final StreamSubscription<double> subscription;
    subscription = source.downloadProgressStream.listen(
      (progress) {
        _cacheReceivedBytes[cacheFilePath] = source.downloadedBytes;
        _syncLockCacheDownloadPriority();
        // The stream replays its last value on listen: a finished download
        // whose file was evicted still says 1.0, which is not a completion.
        if (progress >= 0.999 && !File(cacheFilePath).existsSync()) return;
        if (progress >= 0.999) {
          _completedCacheFiles.add((song.id, cacheFilePath));
        }
        _updateRollingCacheActivity(
          cacheFilePath,
          RollingCacheActivity(
            status: RollingCacheActivityStatus.caching,
            songId: song.id,
            progress: progress.clamp(0, 1),
          ),
        );
        if (progress < 0.999) {
          return;
        }
        _cacheProgressSubscriptions.remove(cacheFilePath);
        _lockCacheSources.remove(cacheFilePath)?.source.resumeDownload();
        unawaited(subscription.cancel());
        late final Future<void> registration;
        registration =
            _registerRollingCacheTrack(
              song: song,
              resolvedSource: resolvedSource,
              cacheFilePath: cacheFilePath,
            ).whenComplete(() {
              _completeRollingCacheActivity(cacheFilePath);
              // A newer registration for the song keeps its entry.
              if (identical(
                _pendingRollingRegistrations[song.id],
                registration,
              )) {
                _pendingRollingRegistrations.remove(song.id);
              }
            });
        _pendingRollingRegistrations[song.id] = registration;
        unawaited(registration);
        _syncSidecarChain();
      },
      onError: (Object error, StackTrace stackTrace) {
        AppLogger.debug(
          'Lock-cached source progress listener failed for ${song.id}: '
          '$error\n$stackTrace',
        );
        _cacheProgressSubscriptions.remove(cacheFilePath);
        _lockCacheSources.remove(cacheFilePath)?.source.resumeDownload();
        unawaited(subscription.cancel());
        _completeRollingCacheActivity(cacheFilePath);
      },
      onDone: () {
        _lockCacheSources.remove(cacheFilePath)?.source.resumeDownload();
        if (_cacheProgressSubscriptions.remove(cacheFilePath) != null) {
          _completeRollingCacheActivity(cacheFilePath);
        }
      },
    );

    _cacheProgressSubscriptions[cacheFilePath] = subscription;
    _syncLockCacheDownloadPriority();
  }

  void _updateRollingCacheActivity(
    String cacheFilePath,
    RollingCacheActivity activity,
  ) {
    _rollingCacheActivities[cacheFilePath] = activity;
    _reportRollingCacheActivity?.call(activity);
    _refreshBufferState(_currentBufferSongId);
  }

  /// How much of [songId], the current song, is playable from local data:
  /// all of it from a file or a finished download, else what the running
  /// download has fetched (read exactly from an Ogg or FLAC partial file, else
  /// its fraction, or bytes at the stream's bitrate when its length is
  /// unknown). Null when nothing is known.
  Duration? _cachedPlayablePosition(String songId, Duration duration) =>
      _cachedPlayable(songId, duration).position;

  /// [_cachedPlayablePosition] and where it came from, for diagnostics:
  /// `full`, `exact`, `progress`, `bitrate` or `none`.
  ({Duration? position, String source}) _cachedPlayable(
    String songId,
    Duration duration,
  ) {
    final item = _currentMediaItem;
    if (item == null || item.id != songId || duration <= Duration.zero) {
      return (position: null, source: 'none');
    }
    if (item.extras?['sourceKind'] == PlaybackSourceKind.file.name ||
        _cacheCompleted(songId)) {
      return (position: duration, source: 'full');
    }
    final probe = _cachedExtent;
    final exact =
        probe != null &&
            probe.songId == songId &&
            probe.path == _partFilePathForSong(songId)
        ? probe.extent
        : null;
    final progress = _activityOfSong(songId)?.value.progress;
    final bitRate = item.extras?['resolvedBitRate'] as int?;
    final bytes = _receivedCacheBytesForSong(songId);
    final Duration cached;
    final String source;
    if (exact != null) {
      cached = exact;
      source = 'exact';
    } else if (progress != null && progress > 0) {
      cached = duration * progress;
      source = 'progress';
    } else if (bytes != null && bitRate != null && bitRate > 0) {
      cached = Duration(milliseconds: bytes * 8 ~/ bitRate);
      source = 'bitrate';
    } else {
      return (position: null, source: 'none');
    }
    if (cached >= duration) return (position: duration, source: source);
    // Whole seconds, so a download does not rebuild the seek bar per chunk.
    return (position: Duration(seconds: cached.inSeconds), source: source);
  }

  /// The partial file the running download of [songId] writes, contiguous
  /// from byte 0 (the full stream, also while an offset stream plays).
  String? _partFilePathForSong(String songId) {
    if (_isDesktopRuntime) {
      return _sidecarDownloader.activeSongId == songId
          ? _sidecarDownloader.activePartFilePath
          : null;
    }
    final entry = _activityOfSong(songId);
    return entry == null ? null : '${entry.key}.part';
  }

  /// The lock-cache activity of [songId]: for the current song only that of
  /// the file it plays, so another quality's download is never shown.
  MapEntry<String, RollingCacheActivity>? _activityOfSong(String songId) {
    final item = _currentMediaItem;
    final path = item?.id == songId ? _downloadPathOf(item) : null;
    return _rollingCacheActivities.entries
        .where(
          (entry) =>
              entry.value.songId == songId &&
              (path == null || entry.key == path),
        )
        .firstOrNull;
  }

  /// Starts the throttled read of the exact cached time: one small file read
  /// at most once an interval (a second), however many chunks arrive. A failed
  /// read or an unknown format leaves the estimate in place. [retry] is the
  /// trailing probe; an event that finds the retries stopped restarts them.
  void _probeCachedExtent(String songId, {bool retry = false}) {
    final item = _currentMediaItem;
    final path = item?.id == songId ? _partFilePathForSong(songId) : null;
    if (item == null ||
        item.extras?['sourceKind'] == PlaybackSourceKind.file.name ||
        _cacheCompleted(songId) ||
        path == null) {
      _cancelCachedExtentTimer();
      return;
    }
    var probe = _cachedExtent;
    if (probe == null || probe.songId != songId || probe.path != path) {
      probe = _cachedExtent = _CachedExtentProbe(songId, path);
    }
    if (!retry && probe.unchanged >= _cachedExtentMaxUnchanged) {
      probe.unchanged = 0;
    }
    final now = DateTime.now();
    final last = probe.lastAt;
    if (probe.inFlight ||
        (last != null && now.difference(last) < cachedExtentInterval)) {
      return;
    }
    probe
      ..inFlight = true
      ..lastAt = now;
    _cachedExtentProbeCount++;
    final current = probe;
    unawaited(
      Future<Duration?>.sync(() => cachedExtentReader(path))
          .catchError((Object _) => null)
          .then((extent) {
            current.inFlight = false;
            // Apply the result only to the probe of the file it was read
            // from: another song, or a restarted download (a new part file
            // for the same song), took over while the read ran.
            final target = _cachedExtent;
            if (target == null ||
                target.songId != current.songId ||
                target.path != current.path) {
              return;
            }
            final best = target.extent;
            if (extent != null && (best == null || extent > best)) {
              target.extent = extent;
              target.unchanged = 0;
            } else {
              target.unchanged++;
            }
            _refreshBufferState(_currentBufferSongId, probe: false);
            _armCachedExtentTimer(target);
          }),
    );
  }

  /// Probes once more after an interval, so a download that grows while the
  /// player sends no buffer events (a held or slow Android stream) is still
  /// followed. Stops after a streak of unchanged results (a stalled
  /// download); the next buffer event restarts it. ponytail: 1 Hz tail read
  /// while a partial download of the current song grows; the only Timer of
  /// the probe, an event-driven read with its own throttle is the alternative
  /// if the player ever reports its buffer on a steady clock.
  void _armCachedExtentTimer(_CachedExtentProbe probe) {
    if (_cachedExtentTimer?.isActive ?? false) return;
    if (_disposeHandlerStarted ||
        probe.unchanged >= _cachedExtentMaxUnchanged ||
        !identical(_cachedExtent, probe) ||
        _currentMediaItem?.id != probe.songId ||
        _currentMediaItem?.extras?['sourceKind'] ==
            PlaybackSourceKind.file.name ||
        _cacheCompleted(probe.songId) ||
        _partFilePathForSong(probe.songId) != probe.path) {
      return;
    }
    _cachedExtentTimer = Timer(cachedExtentInterval, () {
      _cachedExtentTimer = null;
      _probeCachedExtent(probe.songId, retry: true);
    });
  }

  void _cancelCachedExtentTimer() {
    _cachedExtentTimer?.cancel();
    _cachedExtentTimer = null;
  }

  // Sidecar bytes prove linear load progress, never desktop seek progress.
  int? _receivedCacheBytesForSong(String songId, {bool includeRanges = false}) {
    if (_isDesktopRuntime) {
      return _sidecarDownloader.activeSongId == songId
          ? _sidecarDownloader.activeReceivedBytes
          : null;
    }
    final key = _activityOfSong(songId)?.key;
    if (key == null) return null;
    final bytes = _cacheReceivedBytes[key];
    if (!includeRanges) return bytes;
    final source = _lockCacheSources[key]?.source;
    return (bytes ?? 0) + (source?.rangeFetchBytes ?? 0);
  }

  /// Whether the current song plays from the network while its completed
  /// sidecar file is on disk, so a seek can reload it from the file.
  bool _completedSidecarAvailable(String songId) {
    final item = _currentMediaItem;
    if (item == null || item.id != songId) return false;
    if (item.extras?['sourceKind'] == PlaybackSourceKind.file.name) {
      return false;
    }
    final path = item.extras?['sidecarCacheFilePath'] as String?;
    if (path == null || path.isEmpty) return false;
    final file = File(path);
    return file.existsSync() && file.lengthSync() > 0;
  }

  void _completeRollingCacheActivity(String cacheFilePath) {
    _rollingCacheActivities.remove(cacheFilePath);
    _cacheReceivedBytes.remove(cacheFilePath);
    _reportRollingCacheActivity?.call(
      _rollingCacheActivities.values.lastOrNull ??
          const RollingCacheActivity.idle(),
    );
    _refreshBufferState(_currentBufferSongId);
  }

  Future<void> _registerRollingCacheTrack({
    required SongsTableData song,
    required ResolvedPlaybackSource resolvedSource,
    required String cacheFilePath,
  }) async {
    final file = File(cacheFilePath);
    if (!file.existsSync()) {
      return;
    }

    try {
      final bytes = await file.length();
      if (bytes > 0) {
        _reportNetworkUsage?.call(
          category: NetworkUsageCategory.audioStream,
          bytes: bytes,
        );
      }
      await _rollingCacheManager.registerTrack(
        songId: _canonicalSongId(song.id),
        filePath: cacheFilePath,
        format:
            resolvedSource.metadata.format ??
            (resolvedSource.metadata.isTranscoded ? 'transcoded' : null),
        bitRate: resolvedSource.metadata.bitRate,
      );
      await _rollingCacheManager.enforceBudget(
        maxBytes: _readRollingCacheBudgetBytes(),
        keepSongIds: _rollingCacheKeepSongIds(),
      );
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Failed to register rolling cache entry for ${song.id}: '
        '$error\n$stackTrace',
      );
    }
  }

  /// Register rolling-cache progress listeners for any lock-cached entries
  /// in [prepared].
  void _observeLockCacheForPrepared(List<_PreparedQueueItem> prepared) {
    for (final entry in prepared) {
      // Register the source the player holds, never the resolver's own.
      final held = entry.audioSource;
      // ignore: experimental_member_use, reason: as above.
      if (held is LockCachingAudioSource &&
          entry.source.kind == PlaybackSourceKind.lockCachedStream &&
          entry.source.cachedFilePath != null) {
        _observeLockCachingSource(
          song: entry.song,
          resolvedSource: entry.source,
          source: held,
          cacheFilePath: entry.source.cachedFilePath!,
        );
      }
    }
  }
}
