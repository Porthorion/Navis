part of 'navis_audio_handler.dart';

extension _NavisPersistence on NavisAudioHandler {
  Future<void> _restoreQueueAfterStartup() async {
    // Never supersede a command issued while local initialization was pending.
    if (_activeLoadGeneration != 0 || _disposeHandlerStarted) return;
    await _queueLane.enqueue((token) async {
      if (_activeLoadGeneration != 0 || _disposeHandlerStarted) return;
      final stopwatch = Stopwatch()..start();
      AppLogger.startup(StartupEvent.queueRestoreStart);
      await _restoreSavedQueue(token: token, prepareSources: false);
      AppLogger.startup(
        StartupEvent.queueRestoreEnd,
        elapsedMs: stopwatch.elapsedMilliseconds,
        outcome: _queueRestoreOutcome == 'restored'
            ? StartupOutcome.success
            : StartupOutcome.unavailable,
      );
    });
  }

  Future<void> _prepareRestoredQueueForTransport() async {
    if (_restoredQueueIndex == null) return;
    // Not an older attempt's: a newer command may end this one before it runs.
    _queueRestoreOutcome = 'loading';
    await _queueLane.enqueue((token) async {
      if (_restoredQueueIndex == null) {
        _queueRestoreOutcome = 'superseded';
        return;
      }
      await (_cacheMaintenance ??= _maintainCacheBeforePlayback());
      token.checkCancelled();
      await _restoreQueueFromDisk(token: token, prepareSources: true);
    });
  }

  Future<void> _restoreSavedQueue({
    required OperationToken token,
    bool prepareSources = true,
  }) async {
    final generation = ++_loadGeneration;
    _activeLoadGeneration = generation;
    try {
      _queueRestoreOutcome = 'loading';
      await _restoreQueueFromDisk(
        token: token,
        ownershipGeneration: generation,
        prepareSources: prepareSources,
      ).timeout(_timeouts.queueRestore);
    } on TimeoutException catch (error, stackTrace) {
      token.cancel();
      _queueRestoreOutcome = 'timeout';
      if (_isActiveLoadGeneration(generation)) {
        _completeQueueLoad(generation);
        _activeLoadGeneration = ++_loadGeneration;
      }
      // A native load cannot be cancelled by a Dart timeout. Retire its
      // player before another command can use it or receive its events.
      await _recoverPlayersFromTimeout(
        generation: generation,
        operation: 'saved queue restore',
      );
      await _clearQueueInternal(persist: false);
      // Keep the saved queue: large queues restore their current item
      // first, so a timeout is transient and must not lose the user's queue.
      AppLogger.warning(
        'Queue restore timed out; keeping the saved queue. '
        '$error\n$stackTrace',
      );
    } on OperationCancelledException {
      if (_queueRestoreOutcome != 'timeout') {
        _queueRestoreOutcome = 'superseded';
      }
    } on Object catch (error, stackTrace) {
      if (token.isCancelled) {
        _queueRestoreOutcome = 'superseded';
        return;
      }
      if (_standDownForDamage(error)) return;
      _queueRestoreOutcome = 'failed';
      AppLogger.error(
        'Queue restore failed. Clearing persisted queue to keep playback functional.',
        error,
        stackTrace,
      );
      await _clearPersistedQueueBestEffort();
    }
  }

  Future<void> _retryDeferredQueueRestoreOnce() async {
    await _ready;
    // A Play that is already restoring the saved queue needs no retry; a
    // later one waits for this retry instead.
    if (!_canRetryDeferredQueueRestore ||
        _prepareQueueForUserPlayInFlight != null ||
        _damage?.value != null) {
      return;
    }
    // Queued behind, never superseding, a command already in the lane; any
    // later queue command cancels it.
    await _queueLane.enqueue((token) async {
      if (token.isCancelled || !_canRetryDeferredQueueRestore) return;
      AppLogger.info('Retrying the deferred startup queue restore.');
      _queueRestoreRetryCount++;
      await _restoreSavedQueue(token: token, prepareSources: false);
    });
  }

  bool get _canRetryDeferredQueueRestore =>
      _restoreDeferred &&
      !_disposeHandlerStarted &&
      _radioStation == null &&
      !_hasQueue &&
      !_isLoading;

  Future<void> _clearPersistedQueueBestEffort() async {
    try {
      await _playQueueDao.clearQueue();
      _savedQueueIds = null;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Persisted queue clear failed during startup fallback: '
        '$error\n$stackTrace',
      );
    }
  }

  Future<void> _restorePersistedQueueForPrepareIfEmpty() async {
    await _startupQueueRestore;
    if (_radioStation != null || _hasQueue) {
      AppLogger.debug(
        'Android Auto prepare: active queue already available '
        '(queue=${_queueItems.length} radio=${_radioStation != null}).',
      );
      return;
    }

    final owner = _activeLoadGeneration;
    final queuedSongs = await _playQueueDao.getQueueItems();
    // A queue command issued during the read is newer than this restore.
    if (!_isActiveLoadGeneration(owner)) return;
    if (queuedSongs.isEmpty) {
      AppLogger.debug('Android Auto prepare: no persisted queue to restore.');
      return;
    }

    AppLogger.info(
      'Android Auto prepare: restoring persisted queue without autoplay '
      '(count=${queuedSongs.length}).',
    );
    await _restoreQueueInLane();
  }

  /// Restores the queue paused in the lane, so an edit made while it loads
  /// applies to the whole queue. Without [reload], only if nothing is listed;
  /// with it, unless the player holds the listed queue: that is ready, and may
  /// be playing. False when a newer command ended it.
  Future<bool> _restoreQueueInLane({bool reload = false}) async {
    // A new queue that is already coming is the newer one.
    if (_incoming?.modes != null) {
      _queueRestoreOutcome = 'superseded';
      return true;
    }
    var finished = false;
    await _queueLane.enqueue((token) async {
      final held =
          _radioStation == null &&
          _hasQueue &&
          !_queueUnheld &&
          _sequenceMatchesQueue(_player) &&
          _player.processingState != ProcessingState.idle &&
          _player.processingState != ProcessingState.loading;
      if (reload && !held || _radioStation == null && !_hasQueue) {
        await _restoreQueueFromDisk(token: token);
      }
      finished = !token.isCancelled;
    });
    return finished;
  }

  Future<bool> _prepareBestAvailableQueueForUserPlay(
    int transportGeneration,
  ) async {
    final inFlight = _prepareQueueForUserPlayInFlight;
    if (inFlight != null) {
      final prepared = await inFlight;
      if (!_isCurrentTransportIntent(transportGeneration) ||
          _radioStation != null ||
          (_hasQueue && _restoredRow == null)) {
        return prepared;
      }
      // A newer Play may have joined preparation owned by an older transport
      // intent. Restart only for the newest caller if no playable queue won.
    }
    if (!_isCurrentTransportIntent(transportGeneration)) return true;

    final preparation = _prepareBestAvailableQueueForUserPlayOnce(
      transportGeneration,
    );
    _prepareQueueForUserPlayInFlight = preparation;
    try {
      return await preparation;
    } finally {
      if (identical(_prepareQueueForUserPlayInFlight, preparation)) {
        _prepareQueueForUserPlayInFlight = null;
      }
    }
  }

  Future<bool> _prepareBestAvailableQueueForUserPlayOnce(
    int transportGeneration,
  ) async {
    await _ready;
    if (!_isCurrentTransportIntent(transportGeneration)) return true;
    await _startupQueueRestore;
    if (!_isCurrentTransportIntent(transportGeneration)) return true;
    final deferredRestore = _deferredQueueRestoreRetry;
    if (deferredRestore != null) await deferredRestore;
    if (!_isCurrentTransportIntent(transportGeneration)) return true;
    bool isCurrent() => _isCurrentTransportIntent(transportGeneration);
    // Supersession is normal completion in the preparation lane. Leave any
    // newer selection alone; Play itself checks its transport ownership.
    if (_radioStation != null || (_hasQueue && _restoredRow == null)) {
      return true;
    }
    if (_restoredRow == null) {
      final persistedSongs = await _playQueueDao.getQueueItems();
      if (!isCurrent()) return true;
      if (persistedSongs.isNotEmpty) {
        // Keep Current, which ends it, lists its own song: wait for that.
        while (!await _restoreQueueInLane()) {
          if (!isCurrent()) return true;
        }
      }
      if (!isCurrent()) return true;
      if (_hasQueue && _restoredRow == null) return true;
    }
    if (_restoredRow != null) {
      await _prepareRestoredQueueForTransport();
      if (!isCurrent()) return true;
      // Only a queue with no playable source falls back to another one. A load
      // that failed or hung, or that a newer command (Keep Current) ended,
      // keeps the queue listed.
      if (_hasQueue &&
          (_restoredRow == null ||
              _queueRestoreOutcome != 'deferred_auth' &&
                  _queueRestoreOutcome != 'empty')) {
        return true;
      }
    }

    // Restore can advance load ownership itself (large queues). Capture that
    // ownership only once restoration is done, before asynchronous fallbacks.
    final queueGeneration = _activeLoadGeneration;
    bool canApplyFallback() =>
        isCurrent() &&
        _requestedPlaying &&
        _isActiveLoadGeneration(queueGeneration);

    // Only the songs below are left for this Play: when they cannot load, it
    // is over.
    _wantedBeforeLoad = false;

    final recentSongs = await _historyDao
        .watchRecentlyPlayedSongs(limit: 50)
        .first;
    if (!canApplyFallback()) return true;
    if (recentSongs.isNotEmpty) {
      AppLogger.info(
        'Android Auto resume: queueing recently played songs '
        '(count=${recentSongs.length}).',
      );
      // Automatic resume: bypass the user-tap retry and its notice.
      _resetFailoverAccounting();
      await _replaceQueueRows(
        recentSongs,
        autoPlay: true,
        expandMatchFlows: false,
        inPlayOrder: false,
      );
      return _hasQueue;
    }

    final likedSongs = await _libraryDao.watchAllStarredSongs().first;
    if (!canApplyFallback()) return true;
    if (likedSongs.isNotEmpty) {
      AppLogger.info(
        'Android Auto resume: queueing liked songs '
        '(count=${likedSongs.length}).',
      );
      // Automatic resume: bypass the user-tap retry and its notice.
      _resetFailoverAccounting();
      await _replaceQueueRows(
        likedSongs,
        autoPlay: true,
        expandMatchFlows: false,
        inPlayOrder: false,
      );
      return _hasQueue;
    }

    AppLogger.info('Android Auto resume: trying random song fallback.');
    return await _startInstantRadio(
      autoPlay: true,
      isCurrent: canApplyFallback,
    );
  }

  Future<void> _persistSafely(
    Future<void> Function() persistOperation, {
    required String context,
  }) {
    // Queue replacement and delayed position saves may be issued from
    // different lanes. Commit them in issue order so an older asynchronous
    // write cannot land after a newer queue/current-index snapshot.
    final queued = Stopwatch()..start();
    final write = _persistTail.then((_) async {
      final waitedMs = queued.elapsedMilliseconds;
      final running = Stopwatch()..start();
      await navisPersistSafely(
        persistOperation,
        context: context,
        logWarning: AppLogger.warning,
      );
      final ranMs = running.elapsedMilliseconds;
      _persistOperationCount++;
      _persistRunMs += ranMs;
      _persistContextCounts[context] =
          (_persistContextCounts[context] ?? 0) + 1;
      if (ranMs >= 500) {
        _slowPersistence.add(<String, Object?>{
          'context': context,
          'waitedMs': waitedMs,
          'ranMs': ranMs,
        });
        if (_slowPersistence.length > 8) _slowPersistence.removeAt(0);
      }
    });
    _persistTail = write.catchError((Object error, StackTrace stackTrace) {
      AppLogger.warning('Playback persistence lane failed: $error');
    });
    return write;
  }

  Future<void> _persistPosition() {
    return _persistQueueState();
  }

  /// Saves the listed queue now, songs included.
  Future<void> _saveListedQueue() {
    // Closing makes its own save.
    if (_disposeHandlerStarted) return Future<void>.value();
    _queueItemsPersistContext = 'queue selection';
    return _flushQueueItemsPersistence();
  }

  /// Saves the songs now; once closing began its own save does that.
  Future<void> _saveQueueSongs(String context) {
    if (_disposeHandlerStarted) return Future<void>.value();
    return _persistSafely(
      () => _persistQueueState(includeQueueItems: true),
      context: context,
    );
  }

  /// Each song's unshuffled position while shuffle is on, for saving.
  List<int>? _originalRanksFor(List<String> playOrder) {
    if (!_shuffleEnabled) return null;
    final original = _originalOrder;
    if (original == null) return null;
    final ranks = reconcileOriginalRanks(playOrder, original);
    // Keep the reconciled order, so later edits reconcile against it.
    final byRank = unshuffledIndices(ranks);
    _originalOrder = <String>[for (final i in byRank) playOrder[i]];
    return ranks;
  }

  void _scheduleQueueItemsPersistence({required String context}) {
    _savedQueueIds = null;
    // Closing has saved, or is saving, the queue.
    if (_disposeHandlerStarted) return;
    _queueItemsPersistTimer?.cancel();
    _queueItemsPersistContext = context;
    // Coalesce bursts, but never postpone a save by more than two seconds.
    final firstPending = _queueItemsPersistFirstScheduledAt ??= DateTime.now();
    final waited = DateTime.now().difference(firstPending);
    const settle = Duration(milliseconds: 300);
    const maxWait = Duration(seconds: 2);
    _queueItemsPersistTimer = Timer(
      waited + settle > maxWait
          ? (maxWait - waited).isNegative
                ? Duration.zero
                : maxWait - waited
          : settle,
      () => unawaited(_flushQueueItemsPersistence()),
    );
  }

  /// Writes a scheduled full-queue persistence now, if one is pending.
  Future<void> _flushQueueItemsPersistence() async {
    final context = _queueItemsPersistContext;
    _queueItemsPersistTimer?.cancel();
    _queueItemsPersistTimer = null;
    _queueItemsPersistContext = null;
    _queueItemsPersistFirstScheduledAt = null;
    if (context == null) return;
    await _persistSafely(
      () => _persistQueueState(includeQueueItems: true),
      context: context,
    );
  }

  void _scheduleTransportPersistence({required String context}) {
    _transportPersistTimer?.cancel();
    _transportPersistTimer = Timer(const Duration(milliseconds: 250), () {
      _transportPersistTimer = null;
      unawaited(_persistSafely(_persistPosition, context: context));
    });
  }

  /// Schedules a save when the current row, or the position of a paused song,
  /// is not the one last asked for. Desktop engines repeat the index with
  /// every position and buffer report, so this must not restart a pending
  /// save, which reads the place when it runs (#1556).
  void _savePlaceIfChanged() {
    if (_radioStation != null || !_hasQueue || !_placeKnown) return;
    final place = (_listedIndex, _player.playing ? null : _listedPosition);
    if (place == _requestedPlace) return;
    _requestedPlace = place;
    if (_transportPersistTimer == null) {
      _scheduleTransportPersistence(context: 'current index update');
    }
  }

  /// Whether the listed row and position are those of one song. An unheld
  /// queue keeps its own place. Otherwise the player gives it: while a load
  /// has not landed, was stopped or failed, or a rebuilt player is still empty,
  /// the row can be the next song's and the position the last one's.
  bool get _placeKnown =>
      _queueUnheld ||
      _incoming == null &&
          !_loadNotLanded &&
          _player.processingState != ProcessingState.loading &&
          _player.processingState != ProcessingState.idle &&
          _listedIndex != null;

  /// Saves the song that is heard, with its place, before a load or a station
  /// hides it: the saves made during a load keep what is stored. Not awaited:
  /// a stuck database must not hold the load back. Desktop only.
  void _savePlaceBeforeLoad() {
    if (!_isDesktopRuntime ||
        _disposeHandlerStarted ||
        _radioStation != null ||
        !_hasQueue ||
        _queueUnheld ||
        !_placeKnown) {
      return;
    }
    final stale = _songsUnsaved;
    final save = _queueSaveAt(_listedIndex, _listedPosition.inMilliseconds);
    unawaited(
      _persistSafely(() async {
        if (stale) return await _writeQueue(save, withSongs: true);
        if (!listEquals(_savedQueueIds, save.songIds)) return;
        final row = _storedRow(
          save.row,
          _canonicalIds(save.songIds),
          await _playQueueDao.getQueueSongIds(),
        );
        if (row == null) return;
        await _playQueueDao.savePlaybackState(
          currentIndex: row,
          shuffleMode: save.shuffle,
          repeatMode: save.repeat,
          positionMs: save.positionMs,
        );
      }, context: 'before a load'),
    );
  }

  /// Desktop: a song was passed over, and row [row] of [songIds] is on screen
  /// from its start. The player can stay idle until Play, and then no other
  /// save brings that row. Nothing is written unless [songIds] is the stored
  /// queue: a new one that fails leaves the stored place alone.
  Future<void> _persistPassedOver(List<String> songIds, int row) async {
    final stored = await _playQueueDao.getQueueState();
    if (stored == null ||
        stored.currentIndex == row ||
        !listEquals(
          await _playQueueDao.getQueueSongIds(),
          _canonicalIds(songIds),
        )) {
      return;
    }
    await _playQueueDao.savePlaybackState(
      currentIndex: row,
      shuffleMode: stored.shuffleMode,
      repeatMode: stored.repeatMode,
    );
  }

  /// While songs wait to be saved, a row alone would point into other songs.
  bool get _songsUnsaved =>
      _queueItemsPersistTimer != null ||
      !listEquals(_listedQueueIds, _savedQueueIds);

  /// The listed queue as it is now, to be saved with this place.
  _QueueSave _queueSaveAt(int? row, int positionMs) {
    final songIds = _listedQueueIds;
    return (
      songIds: songIds,
      row: row,
      positionMs: positionMs,
      repeat: switch (_desiredLoopMode) {
        LoopMode.one => schema.RepeatMode.one,
        LoopMode.all => schema.RepeatMode.all,
        LoopMode.off => schema.RepeatMode.off,
      },
      shuffle: _shuffleEnabled
          ? schema.ShuffleMode.all
          : schema.ShuffleMode.off,
      originalOrder: _originalRanksFor(songIds),
    );
  }

  Future<void> _writeQueue(_QueueSave save, {required bool withSongs}) async {
    if (!withSongs) {
      return await _playQueueDao.savePlaybackState(
        currentIndex: save.row,
        shuffleMode: save.shuffle,
        repeatMode: save.repeat,
        positionMs: save.positionMs,
      );
    }
    _savedQueueIds = null;
    final whole = await _playQueueDao.saveQueue(
      currentIndex: save.row,
      // A song a sync renamed may still wait here under its old id.
      songIds: _canonicalIds(save.songIds),
      shuffleMode: save.shuffle,
      repeatMode: save.repeat,
      positionMs: save.positionMs,
      originalOrder: save.originalOrder,
    );
    // Rows of a queue saved without some songs are not the listed ones.
    if (whole) _savedQueueIds = save.songIds;
  }

  List<String> _canonicalIds(List<String> ids) => [
    for (final id in ids) _canonicalSongId(id),
  ];

  /// [closing] marks the save that closing makes.
  Future<void> _persistQueueState({
    bool includeQueueItems = false,
    bool closing = false,
  }) async {
    // Don't persist radio state into the song queue table.
    if (_radioStation != null) {
      return;
    }
    if (!_hasQueue) {
      // The queue was cleared, though the player may still have to stop.
      if (_clearOwed) {
        await _playQueueDao.clearQueue();
        _savedQueueIds = null;
      }
      return;
    }

    PlayQueueTableData? stored;
    var storedIds = const <String>[];
    final reads =
        _isDesktopRuntime &&
        !(_placeKnown && (includeQueueItems || _songsUnsaved));
    if (reads) {
      stored = await _playQueueDao.getQueueState();
      storedIds = await _playQueueDao.getQueueSongIds();
      // A command may have run during the reads; nothing below waits.
      if (_radioStation != null || !_hasQueue) return;
    }

    final withSongs = includeQueueItems || _songsUnsaved;
    // Once closing began only its own save brings the songs up to date.
    if (withSongs && !includeQueueItems && !closing && _disposeHandlerStarted) {
      return;
    }
    var row = _listedIndex;
    var positionMs = _listedPosition.inMilliseconds;
    if (reads) {
      final songIds = _canonicalIds(_listedQueueIds);
      if (withSongs) {
        if (!_placeKnown) {
          final kept = _keptRow(stored?.currentIndex, storedIds, songIds);
          positionMs = kept == null ? 0 : stored!.positionMs;
          row = kept ?? row;
        }
      } else {
        // Nothing is stored any more.
        if (stored == null) return;
        row = _storedRow(row, songIds, storedIds);
        if (!_placeKnown || row == null) {
          row = stored.currentIndex;
          positionMs = stored.positionMs;
        }
      }
      // Ask again once the place is known.
      if (!_placeKnown) _requestedPlace = null;
    }
    await _writeQueue(_queueSaveAt(row, positionMs), withSongs: withSongs);
  }

  /// The row of listed row [row] in the stored list. The library can have
  /// removed stored songs, or the player refused some that stay stored.
  int? _storedRow(int? row, List<String> songIds, List<String> storedIds) =>
      listEquals(storedIds, songIds)
      ? row
      : _onlyRowOf(songIds.elementAtOrNull(row ?? -1), storedIds);

  /// Where [songIds] has the stored song whose position is stored with it. A
  /// song that is there twice counts only on its own row, or on the one that
  /// loads: a failed stream loads its song again.
  int? _keptRow(int? row, List<String> storedIds, List<String> songIds) {
    if (row == null || row < 0 || row >= storedIds.length) return null;
    if (listEquals(storedIds, songIds)) return row;
    final loading = _listedIndex;
    return loading != null && songIds.elementAtOrNull(loading) == storedIds[row]
        ? loading
        : _onlyRowOf(storedIds[row], songIds);
  }

  /// The row of [id] in [songIds], or null when it is there twice or not.
  int? _onlyRowOf(String? id, List<String> songIds) {
    final first = songIds.indexWhere((songId) => songId == id);
    return first >= 0 && songIds.lastIndexOf(id!) == first ? first : null;
  }
}

/// What one save of the queue writes.
typedef _QueueSave = ({
  List<String> songIds,
  int? row,
  int positionMs,
  schema.RepeatMode repeat,
  schema.ShuffleMode shuffle,
  List<int>? originalOrder,
});
