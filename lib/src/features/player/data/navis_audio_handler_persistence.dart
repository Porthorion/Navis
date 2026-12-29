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
    await _queueLane.enqueue((token) async {
      await _prepareRestoredQueueInLane(token);
    });
  }

  Future<void> _prepareRestoredQueueInLane(OperationToken token) async {
    if (_restoredQueueIndex == null) return;
    await (_cacheMaintenance ??= _maintainCacheBeforePlayback());
    token.checkCancelled();
    await _restoreQueueFromDisk(token: token, prepareSources: true);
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
        _prepareQueueForUserPlayInFlight != null) {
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
      _queueRestoreOutcome == 'deferred_auth' &&
      !_disposeHandlerStarted &&
      _radioStation == null &&
      _queueItems.isEmpty &&
      !_isLoading;

  Future<void> _clearPersistedQueueBestEffort() async {
    try {
      await _playQueueDao.clearQueue();
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Persisted queue clear failed during startup fallback: '
        '$error\n$stackTrace',
      );
    }
  }

  Future<void> _restorePersistedQueueForPrepareIfEmpty() async {
    await _startupQueueRestore;
    if (_radioStation != null || _queueItems.isNotEmpty) {
      AppLogger.debug(
        'Android Auto prepare: active queue already available '
        '(queue=${_queueItems.length} radio=${_radioStation != null}).',
      );
      return;
    }

    final queuedSongs = await _playQueueDao.getQueueItems();
    if (queuedSongs.isEmpty) {
      AppLogger.debug('Android Auto prepare: no persisted queue to restore.');
      return;
    }

    AppLogger.info(
      'Android Auto prepare: restoring persisted queue without autoplay '
      '(count=${queuedSongs.length}).',
    );
    await _restoreQueueOutsideLane();
  }

  /// A restore by a caller that is not in the queue lane.
  Future<void> _restoreQueueOutsideLane() async {
    _restoresOutsideLane++;
    try {
      await _restoreQueueFromDisk();
    } finally {
      _restoresOutsideLane--;
      _onQueueLane();
    }
  }

  Future<bool> _prepareBestAvailableQueueForUserPlay(
    int transportGeneration,
  ) async {
    final inFlight = _prepareQueueForUserPlayInFlight;
    if (inFlight != null) {
      final prepared = await inFlight;
      if (!_isCurrentTransportIntent(transportGeneration) ||
          _radioStation != null ||
          (_queueItems.isNotEmpty && _restoredQueueIndex == null)) {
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
    if (_radioStation != null ||
        (_queueItems.isNotEmpty && _restoredQueueIndex == null)) {
      return true;
    }
    if (_restoredQueueIndex == null) {
      final persistedSongs = await _playQueueDao.getQueueItems();
      if (!isCurrent()) return true;
      if (persistedSongs.isNotEmpty) await _restoreQueueOutsideLane();
      if (!isCurrent()) return true;
      if (_queueItems.isNotEmpty && _restoredQueueIndex == null) return true;
    }
    if (_restoredQueueIndex != null) {
      await _prepareRestoredQueueForTransport();
      if (!isCurrent()) return true;
      if (_restoredQueueIndex == null && _queueItems.isNotEmpty) return true;
    }

    // Restore can advance load ownership itself (large queues). Capture that
    // ownership only once restoration is done, before asynchronous fallbacks.
    final queueGeneration = _activeLoadGeneration;
    bool canApplyFallback() =>
        isCurrent() &&
        _requestedPlaying &&
        _isActiveLoadGeneration(queueGeneration);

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
      return _queueItems.isNotEmpty;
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
      return _queueItems.isNotEmpty;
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

  (schema.RepeatMode, schema.ShuffleMode, int) _playbackSaveFields({
    bool includePosition = true,
  }) => (
    switch (_desiredLoopMode) {
      LoopMode.one => schema.RepeatMode.one,
      LoopMode.all => schema.RepeatMode.all,
      LoopMode.off => schema.RepeatMode.off,
    },
    _shuffleEnabled ? schema.ShuffleMode.all : schema.ShuffleMode.off,
    includePosition
        ? (_restoredQueueIndex == null
                  ? _transportPosition
                  : _restoredQueuePosition)
              .inMilliseconds
        : _snapshot.position.inMilliseconds,
  );

  Future<void> _persistLogicalQueue(
    List<String> songIds,
    int index, {
    required int generation,
  }) {
    final immutableIds = List<String>.unmodifiable(songIds);
    final (repeatMode, shuffleMode, positionMs) = _playbackSaveFields();
    return _persistSafely(() async {
      if (!_isActiveLoadGeneration(generation)) return;
      await _writeListedQueue(
        () => _playQueueDao.saveQueue(
          currentIndex: index,
          songIds: immutableIds,
          shuffleMode: shuffleMode,
          repeatMode: repeatMode,
          positionMs: positionMs,
          originalOrder: _originalRanksFor(immutableIds),
        ),
      );
    }, context: 'logical queue selection');
  }

  /// Writes the listed queue, which makes it the stored one.
  Future<void> _writeListedQueue(Future<void> Function() write) async {
    // Before the await: a newer cut during the write must not be cleared.
    _storedQueueStale = false;
    try {
      await write();
    } on Object {
      _storedQueueStale = true;
      rethrow;
    }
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
    _queueSaveOwed = false;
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
    final row = _logicalCurrentIndex;
    if (!_placeKnown || row == null) return;
    final place = (row, _player.playing ? null : _transportPosition);
    if (place == _requestedPlace) return;
    _requestedPlace = place;
    if (_transportPersistTimer == null) {
      _scheduleTransportPersistence(context: 'current index update');
    }
  }

  /// Whether the player holds the current song. While a load has not landed,
  /// was stopped or failed, row and position are not those of a playing song.
  bool get _placeKnown =>
      !_loadNotLanded &&
      _player.processingState != ProcessingState.loading &&
      _player.processingState != ProcessingState.idle;

  /// A save without the songs when the listed row can't be used: every desktop
  /// one, and a phone's while [_storedQueueStale]. The player can hold another
  /// list than the stored one (songs were skipped, or a new queue is not saved
  /// yet), so the row is the playing song's in the stored list. When that is
  /// not known, the stored row and position stay.
  Future<void> _persistPlaceBySong() async {
    final stored = await _playQueueDao.getQueueState();
    if (stored == null) return;
    final ids = _placeKnown
        ? await _playQueueDao.getQueueSongIds()
        : const <String>[];
    // A command may have run during the reads; nothing below waits.
    if (_radioStation != null || _queueItems.isEmpty) return;
    int? row;
    if (!_placeKnown) {
      // Ask again once it is. A list without the song needs no new request:
      // the save that brings the songs brings the row.
      _requestedPlace = null;
    } else if (listEquals(ids, _logicalQueueIds)) {
      row = _logicalCurrentIndex;
    } else {
      row = _onlyRowOf(_resolveCurrentQueueMetadata().mediaItem?.id, ids);
    }
    final (repeatMode, shuffleMode, positionMs) = _playbackSaveFields();
    await _playQueueDao.savePlaybackState(
      currentIndex: row ?? stored.currentIndex,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: row == null ? stored.positionMs : positionMs,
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
        !listEquals(await _playQueueDao.getQueueSongIds(), songIds)) {
      return;
    }
    await _playQueueDao.savePlaybackState(
      currentIndex: row,
      shuffleMode: stored.shuffleMode,
      repeatMode: stored.repeatMode,
    );
  }

  /// The desktop save of the songs while a load has not landed. The row is the
  /// one being loaded, but the position is still the old song's: keep the
  /// stored song and position when it is the one loading or is in the list
  /// once, else start the new row.
  Future<void> _persistDesktopSongsDuringLoad() async {
    final stored = await _playQueueDao.getQueueState();
    final storedIds = await _playQueueDao.getQueueSongIds();
    // A command may have run during the reads; nothing below waits.
    if (_radioStation != null || _queueItems.isEmpty) return;
    final songIds = _logicalQueueIds;
    final storedRow = stored?.currentIndex ?? -1;
    final storedId = storedRow >= 0 && storedRow < storedIds.length
        ? storedIds[storedRow]
        : null;
    // The song itself can be loading again, after its stream failed.
    final loading = _logicalCurrentIndex;
    final row =
        storedId != null &&
            loading != null &&
            songIds.elementAtOrNull(loading) == storedId
        ? loading
        : _onlyRowOf(storedId, songIds);
    // The row check asks again once the load has landed.
    _requestedPlace = null;
    final (repeatMode, shuffleMode, _) = _playbackSaveFields();
    await _playQueueDao.saveQueue(
      currentIndex: row ?? _logicalCurrentIndex,
      songIds: songIds,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: row == null ? 0 : stored!.positionMs,
      originalOrder: _originalRanksFor(songIds),
    );
  }

  /// The row of [id] in [songIds], or null when it is there twice or not.
  int? _onlyRowOf(String? id, List<String> songIds) {
    final first = songIds.indexWhere((songId) => songId == id);
    return first >= 0 && songIds.lastIndexOf(id!) == first ? first : null;
  }

  Future<void> _persistQueueState({
    bool includePosition = true,
    bool includeQueueItems = false,
  }) async {
    // Don't persist radio state into the song queue table.
    if (_radioStation != null) {
      return;
    }
    if (_queueItems.isEmpty) {
      return;
    }
    if (!includeQueueItems && (_isDesktopRuntime || _storedQueueStale)) {
      await _persistPlaceBySong();
      return;
    }

    final (repeatMode, shuffleMode, positionMs) = _playbackSaveFields(
      includePosition: includePosition,
    );
    final resolvedCurrentIndex = _radioStation == null
        ? _logicalCurrentIndex
        : null;

    if (includeQueueItems) {
      if (_isDesktopRuntime && _loadNotLanded) {
        await _persistDesktopSongsDuringLoad();
        return;
      }
      final songIds = _logicalQueueIds;
      await _writeListedQueue(
        () => _playQueueDao.saveQueue(
          currentIndex: resolvedCurrentIndex,
          songIds: songIds,
          shuffleMode: shuffleMode,
          repeatMode: repeatMode,
          positionMs: positionMs,
          originalOrder: _originalRanksFor(songIds),
        ),
      );
      return;
    }

    await _playQueueDao.savePlaybackState(
      currentIndex: resolvedCurrentIndex,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: positionMs,
    );
  }
}
