part of 'navis_audio_handler.dart';

extension _NavisQueueLoading on NavisAudioHandler {
  int _supersedeQueueWork({
    bool isLoading = false,
    String? loadingSongId,
    List<String>? pendingLogicalQueueSongIds,
    bool navigation = false,
    _IncomingQueue? incoming,
  }) {
    _savePlaceBeforeLoad();
    _endIncomingReads();
    _invalidateTranscodeEndOccurrence();
    final previousAnchor = _queueReplacementMetadataAnchor;
    _clearQueueReplacementMetadataAnchor();
    _crossfadeFailedFrom = null;
    _crossfadeDisabledReason = null;
    // The user's command replaces any startup queue still waiting to restore.
    if (_restoreDeferred) {
      _queueRestoreOutcome = 'superseded';
    }
    // A skip keeps the queue that is coming; any other command replaces it or
    // gives it up, and navigation is then the listed queue's again.
    if (!navigation || pendingLogicalQueueSongIds == null) {
      if (_incoming != null && incoming == null && !navigation) {
        _navigationIntent.reset();
      }
      _incoming = incoming;
    }
    _pendingLogicalQueueSongIds = pendingLogicalQueueSongIds == null
        ? null
        : List<String>.unmodifiable(pendingLogicalQueueSongIds);
    if (navigation) {
      _queueLane.cancelForNavigation();
    } else {
      _queueLane.cancelCurrent();
    }
    final generation = ++_loadGeneration;
    _activeLoadGeneration = generation;
    _loadedSourceApplied = false;
    _loadStartSource = _nativeSourceAt(_player.currentIndex);
    _failedAfterApply = false;
    _unopenedSongId = null;
    _isLoading = isLoading;
    _loadingSongId = isLoading ? loadingSongId : null;
    // A superseding load inherits the warm mute; anything else ends it.
    final releaseWarmMute = _warmMuteArmed && !isLoading;
    _warmMuteArmed &= isLoading;
    if (isLoading && loadingSongId != null) {
      final row =
          _pendingLogicalQueueSongs
              ?.where((song) => song.id == loadingSongId)
              .firstOrNull ??
          _remoteRows[loadingSongId];
      final item = row != null
          ? _mediaItemForSong(row)
          : _queueItems.where((item) => item.id == loadingSongId).firstOrNull ??
                (previousAnchor?.mediaItem.id == loadingSongId
                    ? previousAnchor?.mediaItem
                    : null);
      if (item != null) {
        _setQueueReplacementMetadataAnchor(
          expectedIndex: _navigationIntent.desiredIndex ?? 0,
          mediaItem: item,
        );
        _setCurrentMediaItem(item);
      }
    }
    _broadcastPlaybackState();
    _emitSnapshot();
    if (releaseWarmMute) _releaseWarmMute();
    return generation;
  }

  /// Whether the playing deck is held silent for a cold remote warm-up.
  bool get _warmMuted =>
      _warmMuteArmed && _isLoading && !_loadingSourceInPlayer;

  /// The one writer of the playing deck's volume outside a cross-fade ramp:
  /// the warm mute turns every value into silence. While a load has not landed
  /// the queue already names the next song, so the level is [_heldGain]'s,
  /// lowered to the entry the player is on: the old queue can move by itself.
  ///
  /// A remote deck's volume is not the renderer's (decision 9): ReplayGain,
  /// warm mute, ducking and ramps never write it.
  Future<void> _writeActiveVolume() {
    if (_remoteDeck) return Future<void>.value();
    if (_warmMuted) return _player.setVolume(0);
    // While a queue reload loads, the player's early index and the loading
    // state of a newer command both name the wrong song.
    final reloading = _reloadingItem;
    if (reloading != null) {
      return _player.setVolume(_replayGainVolumeFor(reloading));
    }
    if (_loadNotLanded) {
      final sounding = _nativeItemAt(_player.currentIndex);
      if (sounding != null) _lowerHeldGain(sounding);
    } else {
      _heldGain = _replayGainFactorFor(
        _resolveCurrentQueueMetadata().mediaItem,
      );
    }
    return _player.setVolume((_heldGain * _baseVolumeFor()).clamp(0.0, 1.0));
  }

  /// The new queue's lane job is submitted or the queue is given up; with
  /// [sameQueue] false, another selection takes its place.
  void _endIncomingReads({bool sameQueue = true}) {
    _incomingReads?.complete(sameQueue);
    _incomingReads = null;
  }

  /// A tapped song is being saved; its load has not reached the handler.
  bool get _savingSelection {
    final trace = _activeStartupTrace;
    return trace != null &&
        trace.awaitingHandler &&
        _loadingSongId == trace.songId;
  }

  /// A new queue is listed and its first song loads or its fill runs.
  bool get _queueFilling =>
      _isLoading &&
      _pendingLogicalQueueSongIds == null &&
      (_pendingLogicalQueueSongs?.length ?? 0) > 1;

  /// A load is pending and its song is not the audible one yet.
  bool get _loadNotLanded =>
      (_isLoading || _pendingLogicalQueueSongIds != null) &&
      !_loadingSourceInPlayer;

  /// For a source that can start to sound before its load has landed: it must
  /// not play above its own level.
  void _lowerHeldGain(MediaItem? item) =>
      _heldGain = math.min(_heldGain, _replayGainFactorFor(item));

  /// A superseded load that still swapped the source writes no level of its
  /// own, and the newer command's writes come later.
  Future<void> _levelSupersededSource() async {
    if (_disposeHandlerStarted) return;
    try {
      await _writeActiveVolume().timeout(_playerResetTimeout);
    } on Object catch (error, stack) {
      AppLogger.warning('Superseded load volume write failed: $error\n$stack');
    }
  }

  /// Desktop holds the old song for a cold [item] only when its sidecar can
  /// be waited on ([_sidecarWaitFor]); there is no origin warm (#681).
  void _armWarmMute(MediaItem? item) {
    if (_remoteDeck) return;
    if (_isDesktopRuntime && _sidecarWaitFor(item) == null) return;
    _warmMuteArmed = true;
    _emitSnapshot();
    _applyWarmMute();
  }

  /// Applies the mute state to the deck: silence and the loop pin, or, once
  /// the mute is released, the volume and loop mode the user's state asks for.
  void _applyWarmMute() => unawaited(
    Future.wait<void>([_writeActiveVolume(), _syncNativeLoopMode()]).then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) =>
          AppLogger.warning('Warm mute write failed: $error\n$stack'),
    ),
  );

  void _releaseWarmMute() {
    _emitSnapshot();
    _applyWarmMute();
  }

  /// The song of the player's entry at [index], also for a rolling-cache
  /// source, which carries no tag.
  MediaItem? _nativeItemAt(int? index) => switch (_nativeSourceAt(index)) {
    final source? => _mediaItemOfSource(source),
    null => null,
  };

  IndexedAudioSource? _nativeSourceAt(int? index) {
    final sequence = _player.sequence;
    return index == null || index < 0 || index >= sequence.length
        ? null
        : sequence[index];
  }

  /// True once the loading song's source is in the player: the queue apply
  /// returned, or a navigation's seek has landed on another entry that holds
  /// the loading song while the seek call is still pending (that path never
  /// goes through the apply). The entry that played when the load began does
  /// not count, even for the same song id: a replacement of the song now
  /// playing, a restart or a recovery reload has not reached its source yet.
  /// While an apply is in flight the new entries are already in the sequence
  /// but the load has not finished, so only the apply's return counts.
  bool get _loadingSourceInPlayer {
    if (_loadedSourceApplied) return true;
    if (_sourceAppliesInFlight > 0) return false;
    final loadingSongId = _loadingSongId;
    final source = _nativeSourceAt(_player.currentIndex);
    return loadingSongId != null &&
        source != null &&
        !identical(source, _loadStartSource) &&
        navisNativeSourceSongId(source) == loadingSongId;
  }

  bool _isActiveLoadGeneration(int generation) =>
      generation == _activeLoadGeneration;

  void _clearQueueReplacementMetadataAnchor() {
    _queueReplacementMetadataAnchor = null;
    _reorderMetadataAnchor = null;
  }

  /// The playing row in [_queueItems]. While a reorder anchor is pending the
  /// native index is stale, so the anchored item (by identity) wins.
  int? _playingRow() {
    final anchored = _reorderMetadataAnchor?.mediaItem;
    if (anchored != null) {
      final row = _queueItems.indexWhere((item) => identical(item, anchored));
      if (row >= 0) return row;
    }
    return _player.currentIndex;
  }

  /// Before a native edit moves the playing row, pins the current song to
  /// [landing] of its present row (null: it leaves the player). The native
  /// index event follows the edit late; until it does, the old index applied
  /// to the new queue would name another song. Replaces any earlier anchor,
  /// keeping the index the player still reports. [steps] says the edit takes
  /// more than one native step; so do two edits in a row.
  void _anchorPlayingRow(int? Function(int row) landing, {bool steps = false}) {
    final current = _playingRow();
    final pending = _reorderMetadataAnchor != null;
    final stale = pending ? _reorderStaleIndex : _player.currentIndex;
    _reorderMetadataAnchor = null;
    _reorderStepsTimer?.cancel();
    if (current == null ||
        stale == null ||
        current < 0 ||
        current >= _queueItems.length) {
      return;
    }
    final newIndex = landing(current);
    if (newIndex == null || newIndex == stale) return;
    _reorderStaleIndex = stale;
    _reorderMetadataAnchor = NavisQueueReplacementMetadataAnchor(
      expectedIndex: newIndex,
      mediaItem: _queueItems[current],
    );
    if (steps || pending) _awaitReorderSteps();
  }

  /// Whether the anchor holds although the player may report any row.
  bool get _reorderStepping =>
      _reorderMetadataAnchor != null &&
      (_rowSwapInFlight || (_reorderStepsTimer?.isActive ?? false));

  /// Holds the anchor whatever row the player reports, until the edit is done
  /// and its last index event had time to arrive. The song itself may have
  /// changed meanwhile, so the index counts again after that.
  void _awaitReorderSteps() {
    _reorderStepsTimer = Timer(const Duration(milliseconds: 250), () {
      if (_disposeHandlerStarted || _reorderMetadataAnchor == null) return;
      if (!_queueLane.isIdle) return _awaitReorderSteps();
      _resolveCurrentQueueMetadata();
      if (_reorderMetadataAnchor == null) {
        _afterQueueEdit(context: 'queue edit settled');
        _handleScrobbleSignals();
      }
    });
  }

  /// A repair's removal returned, so the player's index counts again: a song
  /// that ended during it reports the very index the anchor held against.
  void _releaseSwapPin() {
    // Confirmed during the removal: the player event did the rest.
    final held = _reorderMetadataAnchor != null;
    _resolveCurrentQueueMetadata(); // drops a confirmed anchor
    if (_disposeHandlerStarted ||
        !held ||
        _reorderStepping ||
        // A failed player has not moved on; its index may never follow.
        _player.processingState == ProcessingState.idle) {
      return;
    }
    _reorderMetadataAnchor = null;
    final item = _resolveCurrentQueueMetadata().mediaItem;
    if (!_isLoading && item != null) _setCurrentMediaItem(item);
    _afterQueueEdit(context: 'offset entry repair settled');
    _handleScrobbleSignals();
  }

  void _clearPendingLogicalQueue() {
    // A queue still coming over the listed one keeps its pending songs.
    if (_incoming == null) _pendingLogicalQueueSongIds = null;
  }

  void _setQueueReplacementMetadataAnchor({
    required int expectedIndex,
    required MediaItem mediaItem,
  }) {
    _queueReplacementMetadataAnchor = NavisQueueReplacementMetadataAnchor(
      expectedIndex: expectedIndex,
      mediaItem: mediaItem,
    );
  }

  NavisResolvedQueueMetadata _resolveCurrentQueueMetadata() {
    // Until the hand-over, the outgoing song stays the current one.
    if (_outgoingAdvancedMidFade) return _crossfadeOutgoing!.from;
    final departed = _prematureTranscodeDeparture?.item;
    if (departed != null) {
      final index = _departedQueueIndex(departed);
      if (index >= 0) {
        return NavisResolvedQueueMetadata(
          mediaItem: departed,
          currentIndex: index,
        );
      }
    }
    final restoredIndex = _restoredRow;
    if (restoredIndex != null && !_isLoading) {
      return NavisResolvedQueueMetadata(
        mediaItem: _queueItems.elementAtOrNull(restoredIndex),
        currentIndex: restoredIndex,
      );
    }
    if (_unlandedRow case final row? when !_isLoading) {
      final at = row - _deferredHead.length;
      return NavisResolvedQueueMetadata(
        mediaItem: at < 0 ? null : _queueItems.elementAtOrNull(at),
        currentIndex: at,
      );
    }
    final backendCurrentIndex = _player.currentIndex;
    if (!(_isLoading &&
            (_player.processingState == ProcessingState.idle ||
                _queueReplacementMetadataAnchor
                        ?.mediaItem
                        .extras?['sourceKind'] ==
                    null)) &&
        navisIsQueueReplacementMetadataAnchorConfirmed(
          queueItems: _queueItems,
          backendCurrentIndex: backendCurrentIndex,
          anchor: _queueReplacementMetadataAnchor,
        )) {
      _clearQueueReplacementMetadataAnchor();
    }
    final reorder = _reorderMetadataAnchor;
    if (reorder != null &&
        (navisIsQueueReplacementMetadataAnchorConfirmed(
              queueItems: _queueItems,
              backendCurrentIndex: backendCurrentIndex,
              anchor: reorder,
            ) ||
            // The index moved on (skip, auto-advance): the pin is obsolete.
            (!_reorderStepping &&
                backendCurrentIndex != null &&
                backendCurrentIndex != _reorderStaleIndex))) {
      _reorderMetadataAnchor = null;
    }
    final pending = _queueReplacementMetadataAnchor;
    if (_isLoading &&
        pending != null &&
        pending.mediaItem.id == _loadingSongId) {
      return NavisResolvedQueueMetadata(
        mediaItem: _currentMediaItem?.id == pending.mediaItem.id
            ? _currentMediaItem
            : pending.mediaItem,
        // While the song is saved the queue stays on the audible one, which
        // an edit may move.
        currentIndex:
            (_savingSelection && _sequenceMatchesQueue(_player)
                ? _player.currentIndex
                : null) ??
            pending.expectedIndex - _deferredHead.length,
      );
    }
    return navisResolveQueueMetadata(
      queueItems: _queueItems,
      logicalQueueSongIds: _pendingLogicalQueueSongIds,
      backendCurrentIndex: backendCurrentIndex,
      fallbackMediaItem: _currentMediaItem,
      anchor: _queueReplacementMetadataAnchor ?? _reorderMetadataAnchor,
    );
  }

  void _checkQueueWorkCurrent(OperationToken token, int generation) {
    token.checkCancelled();
    if (!_isActiveLoadGeneration(generation)) {
      throw OperationCancelledException();
    }
  }

  void _completeQueueLoad(
    int generation, {
    String? loadingSongId,
    bool failed = false,
  }) {
    if (!_isActiveLoadGeneration(generation)) {
      return;
    }
    _endIncomingReads();
    _activeStartupTrace?.mark(failed ? 'queueLoadFailed' : 'queueLoadComplete');
    _isLoading = false;
    _loadingSongId = null;
    // The volume write below and the loop-mode resync end the warm mute.
    final releaseWarmMute = _warmMuteArmed;
    _warmMuteArmed = false;
    // A failed or completed selection returns metadata authority to the
    // source the player actually holds. Pending metadata must not outlive it.
    final listed = _listedIndex;
    _clearQueueReplacementMetadataAnchor();
    // What never listed is given up: navigation is the listed queue's again.
    if (_incoming != null) {
      _incoming = null;
      _navigationIntent.reset();
    }
    // A restored queue whose load ended early is unloaded again, at its place.
    if (_unlandedRow case final row?
        when _restoredQueuePosition > Duration.zero) {
      _unlandedRow = null;
      _restoredQueueIndex = row - _deferredHead.length;
    }
    _clearPendingLogicalQueue();
    _pendingLogicalQueueSongs = null;
    if (_radioStation == null) {
      // The station is gone, and a request left for it would show buffering.
      _pendingRadioRecovery = null;
      // A failed load that left the player empty keeps the loading song on
      // every platform (#203), so failover or Play can still act on it.
      final departure = _prematureTranscodeDeparture;
      _setCurrentMediaItem(
        departure != null && !departure.sourceReady
            ? departure.item
            : _restoredQueueIndex != null ||
                  _unlandedRow != null ||
                  _player.audioSources.isEmpty
            ? (listed == null || listed < _deferredHead.length
                  ? null
                  : _queueItems.elementAtOrNull(listed - _deferredHead.length))
            : _queueItems.elementAtOrNull(
                _player.currentIndex ?? _queueItems.length,
              ),
      );
    } else {
      _setCurrentMediaItem(_mediaItemForRadioStation(_radioStation!));
    }
    _captureTranscodeEndOccurrence(indexEvent: true);
    _broadcastPlaybackState();
    _applyReplayGainVolume();
    if (releaseWarmMute) {
      _applyWarmMute();
    } else {
      // A cancelled load may have left the loop mode of the queue before it.
      _resyncLoopMode('queue load ended');
    }
    _syncRemotePlaybackStallWatchdog();
    _rearmHeldRemoteRecovery();
    if (_navigationIntent.isPending &&
        _navigationIntent.desiredIndex == _logicalCurrentIndex) {
      _navigationIntent.confirm(_navigationIntent.revision);
    }
    if (loadingSongId != null && failed) {
      _lastFailedSongId = loadingSongId;
    }
    _emitSnapshot();
    // A superseded tap may have moved the player without saving its row.
    if (!_disposeHandlerStarted) {
      _scheduleTransportPersistence(context: 'queue load ended');
    }
    _settleOwedClear();
    _continueIntoDeferredTail();
    // The native player can report a source failure after its load returned
    // but before this load ends (libmpv opens a file after `open` returns, so
    // a 404 lands after the first ready). Recovery ignores a song that is
    // still loading and a failed load throws instead, so only this gap is
    // left unhandled: without this the song stays idle yet playing.
    final lateDsp = _lateDspFailure;
    _lateDspFailure = null;
    if (!failed && lateDsp != null) {
      unawaited(_recoverFromLateDspFailure(lateDsp.error, lateDsp.player));
    }
    final failedAfterApply = _failedAfterApply;
    _loadedSourceApplied = false;
    _loadStartSource = null;
    _failedAfterApply = false;
    // The same for a local file that Next, Previous or a tap could not open.
    if (!failed &&
        (failedAfterApply || _unopenedSongId != null) &&
        _remoteSourceFailed) {
      unawaited(
        _recoverCurrentSongFromRemotePlaybackFailure(
          reason: 'failed while loading',
        ),
      );
    }
  }

  /// Finishes a Clear queue that a newer load overtook and that left nothing
  /// in its place: the player and the saved queue still hold the cleared one.
  void _settleOwedClear() {
    if (!_clearOwed) return;
    unawaited(
      _queueLane
          .enqueue((_) async {
            if (!_clearOwed) return;
            // Songs listed since then replaced the cleared queue, but may
            // not be saved over it.
            if (_hasQueue) {
              _clearOwed = false;
              _scheduleQueueItemsPersistence(context: 'replaced after clear');
              return;
            }
            await _clearQueueInternal(
              persist: true,
              generation: _activeLoadGeneration,
            );
          })
          .catchError((Object error) {
            AppLogger.debug('Owed queue clear did not finish: $error');
          }),
    );
  }

  void _reportDroppedSongs(List<String> songIds, QueueDropReason reason) {
    if (songIds.isEmpty || _droppedSongsController.isClosed) return;
    _droppedSongsController.add(
      QueueSongsDropped(
        songIds: List<String>.unmodifiable(songIds),
        reason: reason,
      ),
    );
  }

  bool _selectionLanded(String songId) {
    final started = _phase1StartedSongId;
    return started != null &&
        _canonicalSongId(started) == _canonicalSongId(songId);
  }

  /// Whether phase 1 has begun for [songId]: the queue lane reached it and
  /// resolved the start song, so a slow load is progress, not a stall.
  bool _selectionBegan(String songId) {
    final began = _phase1BeganSongId;
    return began != null && _canonicalSongId(began) == _canonicalSongId(songId);
  }

  /// Runs a user's song selection ([attempt] is the private replace path).
  /// A selection that ends without its start song reaching phase 1, and with
  /// no newer user intent, is retried once; a drop of that retry throws
  /// [PlaybackSelectionDroppedException]. A selection whose phase 1 has not
  /// begun after [NavisPlaybackTimeouts.userSelectionStall] is traced and
  /// reported once (the lane is busy); from then on it is never retried and
  /// never reported again. Cancellations never throw, so the outcome is
  /// checked after [attempt] returns.
  Future<void> _playUserSelection(
    String? songId,
    Future<void> Function() attempt, {
    String? title,
  }) async {
    final intent = ++_userPlaybackIntent;
    if (songId == null) {
      // A clear: the old queue never comes back, whatever overtakes it.
      _replacedQueue = null;
      return attempt();
    }
    Future<String?> titleOf() async =>
        title ?? (await _libraryDao.getSongById(songId))?.title;
    var notified = false;
    final stallTimer = Timer(_timeouts.userSelectionStall, () {
      if (intent != _userPlaybackIntent || _selectionBegan(songId)) return;
      notified = true;
      _transportTrace.record(
        'userPlayStalled',
        () => <String, Object?>{
          'songId': songId,
          'queueLane': _queueLane.diagnostics,
        },
      );
      AppLogger.warning('User selection $songId has not started.');
      unawaited(
        // A DAO read can fail after dispose; the notice is then moot.
        titleOf()
            .then<String?>((resolved) => resolved, onError: (_) => null)
            .then((resolved) {
              if (_selectionStallController.isClosed) return;
              _selectionStallController.add(
                PlaybackSelectionDroppedException(
                  songId: songId,
                  title: resolved,
                ),
              );
            }),
      );
    });
    try {
      for (var retry = 0; ; retry++) {
        _phase1StartedSongId = null;
        _phase1BeganSongId = null;
        _queueDropReason = null;
        try {
          await attempt();
        } on OperationCancelledException {
          rethrow;
        } on Object catch (error) {
          _transportTrace.record(
            'userPlayFailed',
            () => <String, Object?>{
              'songId': songId,
              'retry': retry,
              // The type only: a message may hold a URL.
              'error': error.runtimeType.toString(),
            },
          );
          rethrow;
        }
        if (intent != _userPlaybackIntent || _selectionLanded(songId)) return;
        final reason = _queueDropReason ?? 'notStarted';
        _transportTrace.record(
          'userPlayDropped',
          () => <String, Object?>{
            'songId': songId,
            'retry': retry,
            'reason': reason,
          },
        );
        AppLogger.warning(
          'User selection $songId did not start ($reason, retry $retry).',
        );
        if (notified) return; // the stall notice already told the user
        if (retry == 1 || !_timeouts.retryDroppedSelection) {
          throw PlaybackSelectionDroppedException(
            songId: songId,
            title: await titleOf(),
          );
        }
      }
    } finally {
      stallTimer.cancel();
    }
  }

  void _emitLoadFailure({
    required String operation,
    required String message,
    String? songId,
    bool isTimeout = false,
  }) {
    _transportTrace.record(
      'loadFailure',
      () => <String, Object?>{
        'operation': operation,
        'songId': songId,
        'timeout': isTimeout,
        'message': redactCredentialQueryParameters(message),
      },
    );
    if (_loadFailureController.isClosed) {
      return;
    }
    _loadFailureController.add(
      PlaybackLoadFailure(
        operation: operation,
        message: message,
        songId: songId,
        isTimeout: isTimeout,
      ),
    );
  }

  void _silenceAbandonedPlayer(NavisPlayer player) {
    // An abandoned remote deck only detaches (dispose); the cast controller
    // alone stops the renderer.
    if (player.isRemote) return;
    // A stuck stop/dispose must never leave an orphan audible. Neither
    // operation depends on the other completing.
    unawaited(
      Future<void>.sync(() => player.setVolume(0)).catchError((Object _) {}),
    );
    unawaited(Future<void>.sync(player.pause).catchError((Object _) {}));
  }

  Future<void> _disposeAbandonedPlayer(NavisPlayer player) async {
    _silenceAbandonedPlayer(player);
    try {
      if (!player.isRemote) await player.stop().timeout(_playerResetTimeout);
    } on Object {
      // Best-effort cleanup only.
    }
    try {
      await player.dispose().timeout(_playerResetTimeout);
    } on Object {
      // Best-effort cleanup only.
    }
  }

  int? _nextPlayableIndexAfterFailure(
    int failedIndex,
    int totalCount, {
    bool wraps = false,
  }) {
    // Past the cap the trouble is not one song: stop quietly on this one.
    if (_autoFailovers >= _maxAutoFailovers) return null;
    final nextIndex = failedIndex + 1;
    if (nextIndex >= 0 && nextIndex < totalCount) {
      return nextIndex;
    }
    return wraps && totalCount > 1 ? 0 : null;
  }

  Future<void> _recoverPlayersFromTimeout({
    required int generation,
    required String operation,
    String? songId,
    String reason = 'timeout',
  }) async {
    AppLogger.warning(
      'Recovering audio players after $reason in $operation '
      '(song=${songId ?? 'n/a'} generation=$generation).',
    );
    _anomalies.event('reload', {'via': 'players', 'reason': reason});
    _cancelCrossfade();
    _resumeLockCacheDownloads();
    _clearFollowerRetention();
    // Native stop may hang; cancel this retired source before the bypass reload.
    final retiredIndex = _player.currentIndex;
    final retiredSource = retiredIndex == null || retiredIndex < 0
        ? null
        : _player.sequence.elementAtOrNull(retiredIndex);
    // A follower's leader is the transport to close.
    final retiredWriter = _lockCacheSourceOf(retiredSource);
    if (retiredWriter != null) await retiredWriter.cancelDownload();
    // Disposing the abandoned player leaves a source the new player took over
    // alone (#674); the reload still builds fresh sources so the retired
    // downloads above stay cancelled.
    for (final entry in _lockCacheSources.entries.toList()) {
      // A retired source must not take the registry slot back by restarting a
      // download (onDownloadStart); the rebuilt queue builds fresh sources.
      entry.value.source.onDownloadStart = null;
      // cancelDownload, not close (#720): after a phase-1 timeout
      // _replaceQueuePhase1 keeps loading its prepared start source, which
      // _prepareSingleItem may have taken from this registry
      // (_runningLockCacheSource), and a closed source refuses to download.
      if (!identical(entry.value.source, retiredWriter)) {
        await entry.value.source.cancelDownload();
      }
      _lockCacheSources.remove(entry.key);
      await _cacheProgressSubscriptions.remove(entry.key)?.cancel();
      _completeRollingCacheActivity(entry.key);
    }
    _lockCacheWarm = null;
    _sidecarChainKey = null;
    _fileSwapPending.clear();
    _silenceAbandonedPlayer(_player);
    final inactive = _crossfadePlayer;
    if (inactive != null) _silenceAbandonedPlayer(inactive);
    await _disposePlayerListeners();

    final previousPlayer = _player;
    final previousInactiveDeck = _crossfadePlayer;
    final previousLoopMode = previousPlayer.loopMode;

    // The old remote deck detaches before its successor starts (decision 9);
    // the cast controller alone stops its renderer.
    if (previousPlayer is RemoteNavisPlayer) previousPlayer.abandon();
    _player = _buildAudioPlayer(enableEqualizer: _equalizerPipelineEnabled);
    _wirePlayerListeners();
    _rebindRadioMetadataServiceToActivePlayer();

    try {
      await _restoreActivePlayerVolume().timeout(_playerResetTimeout);
      await _applyAdjustmentsToPlayer(
        _player,
        _appliedAdjustments,
      ).timeout(_playerResetTimeout);
      await _player.setLoopMode(previousLoopMode).timeout(_playerResetTimeout);
      // A rendering cast deck bakes the equalizer into each track: it must
      // have it before the queue (and so the first load) arrives.
      if (_player.isRemote && _player.capabilities.eq) {
        await _player
            .setEqualizer(_equalizerMessage(_desiredEqualizer))
            .timeout(_playerResetTimeout);
      }
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Failed to restore active player state after timeout recovery: '
        '$error\n$stackTrace',
      );
    }
    // The crossfade setting in its own try, so an earlier timeout (EQ, ...)
    // cannot skip it: the first entry is presented with its tail slot only if
    // the deck knows it.
    if (_player.isRemote) {
      try {
        await _player.setCrossfade(_crossfadeSpec).timeout(_playerResetTimeout);
      } on Object catch (error) {
        AppLogger.warning('Failed to push the crossfade setting: $error');
      }
    }

    // A settings change may have built a new deck meanwhile: keep that one.
    if (identical(_crossfadePlayer, previousInactiveDeck)) {
      _crossfadePlayer = null;
    }
    if (_crossfadeEnabled) _crossfadePlayer ??= _newCrossfadePlayer();
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck != null) {
      try {
        await inactiveDeck
            .setLoopMode(previousLoopMode)
            .timeout(_playerResetTimeout);
        await _applyAdjustmentsToPlayer(
          inactiveDeck,
          _appliedAdjustments,
        ).timeout(_playerResetTimeout);
        await _setVolumeIfChanged(inactiveDeck, 0);
      } on Object catch (error, stackTrace) {
        AppLogger.warning(
          'Failed to restore inactive deck state after timeout recovery: '
          '$error\n$stackTrace',
        );
      }
    }

    unawaited(_disposeAbandonedPlayer(previousPlayer));
    if (previousInactiveDeck != null) {
      unawaited(_disposeAbandonedPlayer(previousInactiveDeck));
    }
  }

  /// The body of [switchOutput]: the new deck is built first, so a factory
  /// that throws changes nothing; the timeout-recovery rebuild then swaps it
  /// in and the queue reloads at the captured song and position. A failed
  /// reload propagates. A station loads on the new deck (a remote deck relays
  /// it live); handed back with play false it is left idle, [play] loads it.
  Future<void> _switchOutput(
    NavisPlayer Function()? remote,
    OperationToken token, {
    Duration? position,
    bool? play,
  }) async {
    await _ready;
    if (remote == null && _outputFactory == null) return;
    _savePlaceBeforeLoad();
    final previous = _player;
    // A remote deck mid-fade hands back index and position as a pair (past
    // the fade midpoint the next track is what was heard); an explicit
    // position keeps the deck's own index.
    final point = position == null && previous is RemoteNavisPlayer
        ? previous.handBackPoint
        : null;
    // A restored queue nobody played yet is not in the player.
    final restored = _restoredQueueIndex;
    final capture = (
      index: restored ?? (point == null ? previous.currentIndex : point.index),
      position:
          position ??
          (restored == null
              ? point?.position ?? previous.position
              : _restoredQueuePosition),
      playing: play ?? _requestedPlaying,
    );
    _prebuiltDeck =
        remote?.call() ?? _playerFactory?.call() ?? _buildBaseAudioPlayer();
    try {
      // Audio-session callbacks are no-ops on a remote deck, so a duck or
      // interruption that began on the other output would never end.
      _isDucked = false;
      _audioInterrupted = false;
      _interruptedTransportGeneration = null;
      // The load behind this switch may still fail and drop its own play.
      final wantedBeforeLoad = _wantedBeforeLoad;
      _supersedeTransportIntent(shouldPlay: capture.playing);
      _wantedBeforeLoad = wantedBeforeLoad;
      await _recoverPlayersFromTimeout(
        generation: _loadGeneration,
        operation: 'output switch',
        reason: 'output switch',
      );
    } finally {
      // A rebuild that never reached the slot leaves the new deck unused; one
      // that took it made the new output active even if it threw afterwards,
      // so later rebuilds must follow it.
      final unused = _prebuiltDeck;
      _prebuiltDeck = null;
      if (unused != null) {
        unawaited(_disposeAbandonedPlayer(unused));
      } else {
        _outputFactory = remote;
      }
    }
    // A newer command took the lane: its load lands on the new deck.
    token.checkCancelled();
    final station = _radioStation;
    if (station == null) {
      // A hand-back past a fade's midpoint resumes the next song: the
      // published current one is still the song the fade began on.
      final index = capture.index;
      await _reloadQueueAfterTimeout(
        capture,
        propagateFailure: true,
        playingSongId:
            point != null &&
                index != null &&
                index != previous.currentIndex &&
                index < _queueItems.length
            ? _queueItems[index].id
            : null,
      );
    } else if (remote != null || capture.playing) {
      await _loadStationOnNewDeck(station, token, play: capture.playing);
    }
    // else: a station handed back paused stays idle on this device with its
    // queue and media item intact; play() loads it.
  }

  Future<void> _loadStationOnNewDeck(
    RadioStationMetadata station,
    OperationToken token, {
    required bool play,
  }) async {
    // A reconnect armed for the old output must not load over this one.
    _pendingRadioRecovery = null;
    _networkRetryTimer?.cancel();
    final item = _mediaItemForRadioStation(station);
    await _runTimedPlayerOperation(
      generation: _loadGeneration,
      operation: 'radio source apply',
      action: () => _player.setAudioSource(
        _radioAudioSource(Uri.parse(station.streamUrl), item),
      ),
      timeout: _playerLoadTimeout,
    );
    token.checkCancelled();
    _radioMetadataService.stop();
    final azura = NavisAudioHandler._tryExtractAzuracast(station.streamUrl);
    _radioMetadataService.startListening(
      stationId: station.stationId,
      azuracastApiUrl: azura?.$1,
      stationShortName: azura?.$2,
    );
    if (play) unawaited(_playWithFocusRecovery());
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  Future<T> _runTimedPlayerOperation<T>({
    required int generation,
    required String operation,
    required Future<T> Function() action,
    String? songId,
    Duration? timeout,
    // Queue edits must commit a native change that succeeded, even if a newer
    // command superseded the generation meanwhile; dropping it would leave
    // the Dart queue and the player out of step.
    bool cancelAfterSuccess = true,
    // For edits of a loaded queue: the player rebuilt after a timeout starts
    // empty, so the materialised queue is loaded into it again.
    bool reloadQueueOnTimeout = false,
    bool extendWhileDownloading = false,
    bool fixedLoadDeadline = false,
    bool Function()? isCurrent,
  }) async {
    timeout ??= _playerLoadTimeout;
    _lastFailedSongId = null;
    _timedPlayerOperationCount++;
    final startupTrace = _activeStartupTrace;
    startupTrace?.mark('player:$operation:start');
    var timedOut = false;
    final elapsed = Stopwatch()..start();
    final operationPlayer = _player;
    final clears = _queueClears;
    // An edit that must be committed even when superseded is still dropped by
    // Clear queue: the lists it would write are gone.
    bool cleared() => !cancelAfterSuccess && clears != _queueClears;
    try {
      final progress =
          extendWhileDownloading && _radioStation == null && songId != null
          ? _PlaybackProgressDeadline(
              initial: timeout,
              idle: _timeouts.progressIdle,
              hardCap: fixedLoadDeadline || timeout > _timeouts.seekProgress
                  ? timeout
                  : _timeouts.seekProgress,
              bytes: _receivedCacheBytesForSong(songId, includeRanges: true),
              buffer: _isDesktopRuntime
                  ? Duration.zero
                  : operationPlayer.bufferedPosition,
            )
          : null;
      final operationFuture = action();
      unawaited(
        operationFuture.then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            if (!timedOut && _isActiveLoadGeneration(generation)) {
              return;
            }
            final loggedError = operation == 'radio source apply'
                ? error.runtimeType
                : error;
            AppLogger.debug(
              'Ignoring late player operation failure for "$operation" '
              '(song=${songId ?? 'n/a'} generation=$generation): '
              '$loggedError\n$stackTrace',
            );
          },
        ),
      );
      final result = progress == null
          ? await operationFuture.timeout(timeout)
          : await _waitForProgressingLoad(
              operationFuture,
              progress,
              player: operationPlayer,
              songId: songId!,
              generation: generation,
              isCurrent: isCurrent,
            );
      startupTrace?.mark('player:$operation:complete');
      if (cleared() ||
          (cancelAfterSuccess && !_isActiveLoadGeneration(generation))) {
        throw OperationCancelledException();
      }
      return result;
    } on TimeoutException {
      final timeoutDuration = elapsed.elapsed;
      startupTrace?.mark('player:$operation:timeout');
      timedOut = true;
      final isCurrent = _isActiveLoadGeneration(generation);
      _transportTrace.record(
        'recovery',
        () => <String, Object?>{
          'decision': 'playerOperationTimedOut',
          'operation': operation,
          'songId': songId,
          'timeoutMs': timeout!.inMilliseconds,
          'current': isCurrent,
        },
      );
      if (isCurrent) _lastFailedSongId = songId;
      if (isCurrent && songId != null) {
        _markSongLockCachingBypassed(
          songId,
          reason: 'player operation "$operation" timed out',
        );
      }
      AppLogger.warning(
        'Playback operation "$operation" timed out after '
        '${(timeoutDuration.inMilliseconds / 1000).toStringAsFixed(1)}s; '
        'recovering the player.',
      );
      final capture = (
        index: _player.currentIndex,
        position: _player.position,
        playing: _player.playing,
      );
      // An enclosing restore timeout may already have retired this player.
      if (identical(_player, operationPlayer)) {
        await _recoverPlayersFromTimeout(
          generation: generation,
          operation: operation,
          songId: songId,
        );
      }
      if (reloadQueueOnTimeout && isCurrent) {
        await _reloadQueueAfterTimeout(capture);
      }
      if (!isCurrent) throw OperationCancelledException();
      throw PlaybackLoadTimeoutException(
        operation: operation,
        songId: songId,
        timeoutDuration: timeoutDuration,
      );
    } on Object {
      // A call that fails after Clear queue is dropped like one that succeeds.
      if (cleared()) throw OperationCancelledException();
      rethrow;
    }
  }

  Future<T> _waitForProgressingLoad<T>(
    Future<T> operation,
    _PlaybackProgressDeadline progress, {
    required NavisPlayer player,
    required String songId,
    required int generation,
    bool Function()? isCurrent,
  }) async {
    final elapsed = Stopwatch()..start();
    var done = false;
    final completed = operation.whenComplete(() => done = true);
    // Observe failures while polling; completed rethrows below.
    final completion = completed.then<void>((_) {}, onError: (Object _) {});
    while (!done) {
      final now = elapsed.elapsed;
      // A new song must retire this engine before its successor uses the lane.
      if (!_isActiveLoadGeneration(generation)) {
        throw TimeoutException('Native load superseded');
      }
      if (isCurrent != null && !isCurrent()) {
        throw OperationCancelledException();
      }
      final canExtend =
          _queueLane.pendingCount == 0 ||
          (_queueLane.pendingCount == 1 && _pendingSeek?.songId == songId);
      if (canExtend) {
        progress.observe(
          now,
          bytes: _receivedCacheBytesForSong(songId, includeRanges: true),
          buffer: _isDesktopRuntime ? Duration.zero : player.bufferedPosition,
          processing: player.processingState,
        );
      }
      if (progress.expired(now) || (!canExtend && now >= progress.initial)) {
        throw TimeoutException('Native load stalled');
      }
      await Future.any<void>([
        completion,
        Future<void>.delayed(const Duration(milliseconds: 250)),
      ]);
    }
    return await completed;
  }

  /// Loads the materialised queue into a player rebuilt after a queue edit
  /// timed out, at the same song and position. Without it the Dart queue
  /// would list songs the empty player does not hold. Runs inside the lane
  /// work that timed out, so waiting edits see matching queues. Songs past
  /// the release window go back to the deferred tail, as do songs that only
  /// cannot play for now with every song beyond them (to the head, before the
  /// current song); songs that can no longer be prepared are dropped.
  ///
  /// Once [token] is cancelled a newer command waits for this work: the load
  /// still finishes, so the player holds the listed queue, but this reload
  /// starts no playback and publishes no current song. An explicit Play
  /// pressed meanwhile plays the old queue until the newer one loads, as in any
  /// pending replacement; pausing here would lose that Play when the newer
  /// command is a skip. It does still emit the queue the player holds on
  /// `queue` (the newer command overwrites it), and if songs were dropped and
  /// the newer command keeps this queue, it schedules the save.
  Future<void> _reloadQueueAfterTimeout(
    ({int? index, Duration position, bool playing}) capture, {
    String? playingSongId,
    bool propagateFailure = false,
    OperationToken? token,
  }) async {
    if (_queueItems.isEmpty) return;
    bool superseded() => token?.isCancelled ?? false;
    // Clear queue during an await leaves nothing to list, publish or save.
    final clears = _queueClears;
    bool cleared() => clears != _queueClears;
    Object? failure;
    StackTrace? failureTrace;
    final dropped = <String>[];
    _anomalies.event('reload', {
      'via': 'queue',
      'targetMs': capture.position.inMilliseconds,
    });
    // A pinned song has its row in the edited list; the captured index is old.
    final pinned = _reorderMetadataAnchor == null ? null : _playingRow();
    var current = (pinned ?? capture.index ?? 0).clamp(
      0,
      _queueItems.length - 1,
    );
    // The captured index is the player's, but the Dart queue may already
    // carry the edit (an entry removed ahead of the playing song, which has
    // not happened natively): follow the song that was playing instead.
    // During a navigation's inline swap the published current song is the
    // provisional target: the player is still on the old song.
    final playingId =
        playingSongId ?? _sidecarSwapPlayingId ?? _currentMediaItem?.id;
    if (playingId != null && _queueItems[current].id != playingId) {
      final moved = <int>[
        for (var i = 0; i < _queueItems.length; i++)
          if (_queueItems[i].id == playingId) i,
      ]..sort((a, b) => (a - current).abs().compareTo((b - current).abs()));
      if (moved.isNotEmpty) current = moved.first;
    }
    final end = math.min(_queueItems.length, current + _queueWindow.ahead + 1);
    final items = _queueItems.sublist(0, end);
    final beyond = _queueItems.sublist(end);
    try {
      final rows = await _rowsForDeferredEntries(
        items.map(_deferredEntryForItem).toList(growable: false),
      );
      final later = <int>{};
      final (prepared: ready, :offsets) = await _prepareRowsConcurrently(
        rows,
        onRetryLater: later.add,
        replacesQueue: true,
      );
      if (cleared()) {
        ready.forEach(_disposeUnattached);
        return;
      }
      if (ready.isEmpty) {
        throw StateError('No queued song can be prepared.');
      }
      // The current song, or the next one that is still available.
      var landedRow = offsets.indexWhere((at) => at != null, current);
      if (landedRow < 0) landedRow = offsets.lastIndexWhere((at) => at != null);
      final from = later.where((row) => row < landedRow).fold(-1, math.max) + 1;
      final to = later
          .where((row) => row > landedRow)
          .fold(items.length, math.min);
      final prepared = [
        for (final at in offsets.sublist(from, to).nonNulls) ready[at],
      ];
      final landed = prepared.indexOf(ready[offsets[landedRow]!]);
      dropped.addAll([
        for (var i = from; i < to; i++)
          if (offsets[i] == null) items[i].id,
      ]);
      // The same song plays on, on another row if songs before it are gone.
      final sameListen =
          offsets[current] != null &&
          _queueItems[current].id == _activeScrobbleSongId &&
          (identical(_queueItems[current], _activeScrobbleItem) ||
              _logicalIndexOf(current) == _activeScrobbleIndex);
      _queueItems
        ..clear()
        ..addAll(prepared.map((item) => item.mediaItem));
      if (sameListen) _activeScrobbleItem = _queueItems[landed];
      _deferredHead.addAll(items.take(from).map(_deferredEntryForItem));
      _deferredTail.insertAll(
        0,
        items.skip(to).followedBy(beyond).map(_deferredEntryForItem),
      );
      // The row counts in the shorter list, should this load fail.
      if (_restoredQueueIndex != null) {
        _restoredQueueIndex = landed;
        if (offsets[current] == null) _restoredQueuePosition = Duration.zero;
      }
      // The gain of the song this player will hold, before it can sound. A
      // write that fails or hangs skips the load.
      _reloadingItem = _queueItems[landed];
      _lowerHeldGain(_reloadingItem);
      try {
        final written = _player;
        await _writeActiveVolume().timeout(_playerResetTimeout);
        if (identical(written, _unlevelledPlayer)) _unlevelledPlayer = null;
        if (cleared()) {
          prepared.forEach(_disposeUnattached);
          return;
        }
        // The rebuilt player starts on its row: there is no old index to pin.
        _reorderMetadataAnchor = null;
        await _player
            .setAudioSources(
              prepared.map((item) => item.audioSource).toList(growable: false),
              initialIndex: landed,
              initialPosition: offsets[current] == null
                  ? Duration.zero
                  : capture.position,
            )
            .timeout(_playerLoadTimeout);
      } finally {
        _reloadingItem = null;
      }
      _unlandedRow = null;
      _restoredQueueIndex = null;
      _observeLockCacheForPrepared(prepared);
      if (cleared()) return;
      if (!superseded()) {
        _setCurrentMediaItem(_queueItems[landed]);
        _reportDroppedSongs(dropped, QueueDropReason.rebuild);
      }
      if (dropped.isNotEmpty) {
        AppLogger.warning(
          'Queue reload after a timeout dropped ${dropped.length} songs '
          'that could not be prepared: ${dropped.take(8).join(', ')}',
        );
      }
      if (_requestedPlaying && !superseded()) {
        unawaited(_playWithFocusRecovery());
      }
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Could not reload the queue after a player timeout. '
        '$error\n$stackTrace',
      );
      failure = error;
      failureTrace = stackTrace;
    }
    if (cleared()) return;
    if (superseded()) {
      queue.add(List<MediaItem>.unmodifiable(_queueItems));
      // A skip keeps this queue and saves its index against it, so the saved
      // songs must match. A replacement saves its own.
      if (dropped.isNotEmpty && _navigationInFlightRevision != null) {
        _scheduleQueueItemsPersistence(context: 'superseded reload');
      }
      return;
    }
    _afterQueueEdit(context: 'reload queue after timeout');
    if (propagateFailure && failure != null) {
      Error.throwWithStackTrace(failure, failureTrace!);
    }
  }

  void _markSongLockCachingBypassed(String songId, {required String reason}) {
    if (!_lockCachingBypassedSongIds.add(songId)) {
      return;
    }
    AppLogger.debug(
      'Bypassing lock-cached playback for song=$songId for the rest of this '
      'session: $reason.',
    );
  }

  void _markPreparedLockCachingBypassed(
    Iterable<_PreparedQueueItem> prepared, {
    required String reason,
  }) {
    for (final entry in prepared) {
      if (entry.source.kind != PlaybackSourceKind.lockCachedStream) {
        continue;
      }
      _markSongLockCachingBypassed(entry.song.id, reason: reason);
    }
  }

  bool _shouldPreferLockCachingForSong(
    String songId, {
    required bool preferLockCaching,
  }) {
    return navisShouldUseLockCachingForSong(
      preferLockCaching: preferLockCaching,
      isBypassedForSong: _lockCachingBypassedSongIds.contains(songId),
    );
  }

  /// Desktop: libmpv could not open the local file at [path] and waits for what
  /// to open instead: the stream of the song the player holds that file for.
  /// Null when the file has to fail: offline, or the server does not have the
  /// song. The file and its cache row stay.
  Future<({String url, void Function() onOpened})?> _streamForUnopenedFile(
    String path,
    bool Function() isWanted,
  ) async {
    final file = File(path.startsWith(r'\\?\') ? path.substring(4) : path);
    final held = [_player, ?_crossfadePlayer]
        .expand((player) => player.sequence)
        .where(
          (source) =>
              source is UriAudioSource &&
              source.uri.isScheme('file') &&
              p.equals(source.uri.toFilePath(), file.path),
        )
        .map((source) => source.tag)
        .whereType<MediaItem>()
        .firstOrNull;
    if (held == null) return null;
    final song = await _libraryDao.getSongById(held.id) ?? _remoteRows[held.id];
    if (song == null || song.serverDeletedAt != null) return null;
    final stream = await _sourceResolver.streamInsteadOf(song, file);
    final uri = stream?.uri;
    if (stream == null ||
        uri == null ||
        (await reconcileNetwork?.call())?.serverReachable == false ||
        !isWanted() ||
        !await RollingCacheSidecarDownloader.answersWithAudio(
          uri,
          userAgent: _playbackUserAgent,
        )) {
      return null;
    }
    return (
      url: uri.toString(),
      onOpened: () => _useStandIn(song, stream, file.path),
    );
  }

  /// The player opened [stream] in place of the local file of [song]: from now
  /// on the queue treats it as the stream it is.
  void _useStandIn(
    SongsTableData song,
    ResolvedPlaybackSource stream,
    String damagedPath,
  ) {
    if (_disposeHandlerStarted) return;
    final streamed = _mediaItemForSong(song, source: stream);
    _standIn = _PreparedQueueItem(
      song: song,
      source: stream,
      mediaItem: streamed,
      audioSource: stream.asAudioSource(tag: streamed),
    );
    if (stream.sidecarCacheFilePath == null) {
      _completedCacheFiles.remove((song.id, damagedPath));
    } else {
      _rememberSidecarSong(song, stream.sidecarCacheFilePath!, stream.uri);
    }
    var changed = false;
    for (var i = 0; i < _queueItems.length; i++) {
      final item = _queueItems[i];
      if (item.id != song.id ||
          item.extras?['sourceKind'] != PlaybackSourceKind.file.name) {
        continue;
      }
      // A like given while mpv waited is not in [song].
      final replaced = streamed.copyWith(
        extras: <String, Object?>{
          ...?streamed.extras,
          'liked': item.extras?['liked'],
        },
      );
      _replaceQueueItem(i, replaced);
      if (identical(item, _currentMediaItem)) _setCurrentMediaItem(replaced);
      changed = true;
    }
    if (!changed) return;
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _emitSnapshot();
  }

  /// [item] as the player holds it once loaded: the stream that stood in for
  /// its local file, if one did.
  _PreparedQueueItem _heldItem(_PreparedQueueItem item) {
    final standIn = _standIn;
    return item.source.isLocal && standIn?.song.id == item.song.id
        ? standIn!
        : item;
  }

  Future<void> _setQueueFromSongs(
    List<SongsTableData> songs, {
    required int startIndex,
    required bool autoPlay,
    required bool persist,
    int? asked,
  }) async {
    final wasLoading = _isLoading;
    final generation = _activeLoadGeneration;
    var unopened = false;
    if (songs.isNotEmpty) {
      if (!_isActiveLoadGeneration(generation)) {
        throw OperationCancelledException();
      }
      final start = startIndex.clamp(0, songs.length - 1);
      _isLoading = true;
      _loadingSongId = songs[start].id;
      _setQueueReplacementMetadataAnchor(
        expectedIndex: start,
        mediaItem: _mediaItemForSong(songs[start]),
      );
      _setCurrentMediaItem(_queueReplacementMetadataAnchor!.mediaItem);
      _broadcastPlaybackState();
      _emitSnapshot();
    }
    try {
      List<_PreparedQueueItem> prepared;
      try {
        prepared = await _prepareQueueItems(songs, preferLockCaching: true);
      } on PlaybackSourceUnavailableException {
        rethrow;
      } on Object catch (error, stackTrace) {
        AppLogger.warning(
          'Queue preparation failed while lock-cached sources were enabled. '
          'Retrying with direct-stream sources. '
          '$error\n$stackTrace',
        );
        prepared = await _prepareQueueItems(songs, preferLockCaching: false);
      }

      if (!_isActiveLoadGeneration(generation)) {
        throw OperationCancelledException();
      }
      if (prepared.isEmpty) {
        await _clearQueueInternal(persist: persist);
        return;
      }

      final clampedIndex = startIndex.clamp(0, prepared.length - 1);
      Future<void> apply() => _applyPreparedQueue(
        prepared,
        startIndex: clampedIndex,
        autoPlay: autoPlay,
        generation: generation,
        asked: asked,
      );
      try {
        await apply();
      } on Object catch (error, stackTrace) {
        final sourceKinds = prepared
            .map((item) => item.source.kind)
            .toList(growable: false);
        final shouldRetry = navisShouldRetryQueueApplyWithDirectSources(
          sourceKinds: sourceKinds,
          error: error,
          isAndroidRuntime: _isAndroidRuntime,
        );
        final isDspFailure = _isAndroidDspRecoverableFailure(error);
        if (!shouldRetry) {
          rethrow;
        }
        if (isDspFailure) {
          AppLogger.warning(
            'Queue apply failed due to Android DSP or float output '
            'initialization. Rebuilding the player and the queue with direct '
            'stream sources. $error\n$stackTrace',
          );
          await _rebuildPlayerAfterDspFailure(error);
        } else {
          _markPreparedLockCachingBypassed(
            prepared,
            reason: 'queue apply failed during fallback to direct stream',
          );
          AppLogger.warning(
            'Lock-cached playback source setup failed. '
            'Retrying queue build with direct stream sources. '
            'sources=${prepared.map((entry) => entry.source.kind.name).toList()} '
            '$error\n$stackTrace',
          );
        }
        prepared = await _prepareQueueItems(songs, preferLockCaching: false);
        try {
          await apply();
        } on Object catch (retryError, retryStackTrace) {
          if (!_isAndroidDspRecoverableFailure(retryError)) {
            rethrow;
          }
          AppLogger.warning(
            'Direct-stream queue apply still hit Android DSP or float output '
            'failure. Forcing plain player rebind and retrying once more. '
            '$retryError\n$retryStackTrace',
          );
          await _rebuildPlayerAfterDspFailure(retryError);
          await apply();
        }
      }

      _observeLockCacheForPrepared(prepared);

      if (persist) {
        await _saveQueueSongs('queue replacement');
      }

      _broadcastPlaybackState();
      _emitSnapshot();
    } on UnopenedFileException {
      unopened = true;
      rethrow;
    } finally {
      if (!wasLoading) _completeQueueLoad(generation, failed: unopened);
    }
  }

  Future<List<_PreparedQueueItem>> _prepareQueueItems(
    List<SongsTableData> songs, {
    required bool preferLockCaching,
  }) async {
    // Resolutions are independent; run a bounded chunk at a time. Order is
    // preserved and the first failure still propagates to the caller.
    const chunkSize = 64;
    final prepared = <_PreparedQueueItem>[];
    for (var offset = 0; offset < songs.length; offset += chunkSize) {
      prepared.addAll(
        await Future.wait(
          songs
              .skip(offset)
              .take(chunkSize)
              .map(
                (song) => _prepareSingleItem(
                  song,
                  preferLockCaching: preferLockCaching,
                ),
              ),
        ),
      );
    }
    _shareLockCacheSources(prepared, replacesQueue: true);
    return prepared;
  }

  /// The lock-cache source already registered for [source]'s cache file, if
  /// any. A rebuilt queue (shuffle, reload) must keep playing from it, whether
  /// or not its download has started: a second source on the same `.part`
  /// would start a second overlapping origin download, and the next-song warm
  /// targets the registered one. Completion, error and teardown unregister it;
  /// a cancelled source stays usable (a later request downloads again). A
  /// writer the player holds counts too when it is no longer registered.
  IndexedAudioSource? _runningLockCacheSource(ResolvedPlaybackSource source) {
    final path = source.cachedFilePath;
    if (source.kind != PlaybackSourceKind.lockCachedStream || path == null) {
      return null;
    }
    return _lockCacheSources[path]?.source ?? _heldLockCacheWriters()[path];
  }

  /// The lock-cache writers the player holds, by cache file path, whether or
  /// not they are registered (a finished download is not, yet a deleted cache
  /// file makes its writer download again). A repeat occurrence in the
  /// playlist stands for its writer. Read from the playlist and the queue
  /// items, which line up while no edit is in flight.
  // ignore: experimental_member_use, reason: as above.
  Map<String, LockCachingAudioSource> _heldLockCacheWriters() {
    final sequence = _player.sequence;
    if (sequence.length != _queueItems.length) return const {};
    return {
      for (var i = 0; i < sequence.length; i++)
        if (_queueItems[i].extras?['cachedFilePath'] case final String path)
          if (switch (sequence[i]) {
                // ignore: experimental_member_use, reason: as above.
                final LockCachingAudioSource writer => writer,
                LockCacheFollowerSource(:final leader) => leader,
                _ => null,
              }
              case final writer?)
            path: writer,
    };
  }

  /// A cache file has one writer: the first entry per file, counting the
  /// sources the player already holds unless [replacesQueue], keeps its
  /// lock-cache source. Later entries of the same song get their own
  /// [LockCacheFollowerSource] on that writer, which serves the completed file,
  /// joins the running download and shares its range answer, so a repeat never
  /// fetches the origin itself. One source instance never sits at two playlist
  /// positions: just_audio derives the native id from the source, and an
  /// adjacent repeat of an id is not seen as an auto-advance.
  void _shareLockCacheSources(
    List<_PreparedQueueItem> prepared, {
    bool replacesQueue = false,
  }) {
    // ignore: experimental_member_use, reason: as above.
    final leaders = <String, LockCachingAudioSource>{
      if (!replacesQueue) ..._heldLockCacheWriters(),
      if (!replacesQueue)
        for (final entry in _lockCacheSources.entries)
          if (_player.sequence.any(
            (s) => identical(_lockCacheSourceOf(s), entry.value.source),
          ))
            entry.key: entry.value.source,
    };
    for (final item in prepared) {
      final path = item.source.cachedFilePath;
      final held = item.audioSource;
      // ignore: experimental_member_use, reason: as above.
      if (path == null || held is! LockCachingAudioSource) continue;
      final leader = leaders[path];
      if (leader == null) {
        leaders[path] = held;
      } else {
        item.audioSource = _withReplayGain(
          LockCacheFollowerSource(leader, tag: item.mediaItem),
          item.mediaItem,
        );
      }
    }
  }

  /// Clears the retain flag of every writer either deck or the registry holds,
  /// so disposing the retired players cancels a download that restarted since
  /// (no follower outlives them): recovery and handler disposal call it first.
  void _clearFollowerRetention() {
    for (final deck in [_player, _crossfadePlayer]) {
      for (final source in deck?.sequence ?? const <IndexedAudioSource>[]) {
        _lockCacheSourceOf(source)?.retainDownloadForFollowers = false;
      }
    }
    for (final entry in _lockCacheSources.values) {
      entry.source.retainDownloadForFollowers = false;
    }
  }

  /// Every lock-cache writer disposal must close, once each: the registered
  /// ones, the player's held writers (a finished-then-evicted one is not
  /// registered) and whatever either deck's sequence reaches.
  // ignore: experimental_member_use, reason: as above.
  Set<LockCachingAudioSource> _lockCacheWritersToClose() {
    // ignore: experimental_member_use, reason: as above.
    final writers = Set<LockCachingAudioSource>.identity();
    for (final entry in _lockCacheSources.values) {
      writers.add(entry.source);
    }
    writers.addAll(_heldLockCacheWriters().values);
    for (final deck in [_player, _crossfadePlayer]) {
      for (final source in deck?.sequence ?? const <IndexedAudioSource>[]) {
        final writer = _lockCacheSourceOf(source);
        if (writer != null) writers.add(writer);
      }
    }
    return writers;
  }

  /// The source the inactive crossfade deck plays for [item]: a follower of
  /// the writer the active deck holds for its cache file, else a plain clone.
  /// A cache file has one writer across both decks and the registry. It stays
  /// on the deck that built it, so the inactive deck never receives a
  /// `LockCachingAudioSource`; after a swap the playing deck reads the other
  /// deck's writer through followers, and navigation warms, the next-song warm
  /// and the keep window keep acting on the one download. [writers] is
  /// [_heldLockCacheWriters], read once per call site; it is empty while the
  /// active sequence and the queue disagree in length, so every row is then a
  /// clone. A writer whose song is not [item]'s (rows that no longer line up)
  /// is skipped for the same reason.
  IndexedAudioSource _inactiveDeckSource(
    _PreparedQueueItem item,
    // ignore: experimental_member_use, reason: as above.
    Map<String, LockCachingAudioSource> writers, {
    bool record = false,
  }) {
    final path = item.source.cachedFilePath;
    final writer =
        item.source.kind == PlaybackSourceKind.lockCachedStream && path != null
        ? writers[path]
        : null;
    final writerSongId = writer == null
        ? null
        : navisNativeSourceSongId(writer);
    if (writer == null ||
        writerSongId == null ||
        _canonicalSongId(writerSongId) != _canonicalSongId(item.mediaItem.id)) {
      return _withReplayGain(
        item.source.asClonedAudioSource(tag: item.mediaItem),
        item.mediaItem,
        record: record,
      );
    }
    // The follower's deck may be disposed or reloaded while this writer's
    // deck plays on: its owner then keeps the download (see the vendored flag).
    writer.retainDownloadForFollowers = true;
    return _withReplayGain(
      LockCacheFollowerSource(writer, tag: item.mediaItem),
      item.mediaItem,
      record: record,
    );
  }

  MediaItem _mediaItemForSong(
    SongsTableData song, {
    ResolvedPlaybackSource? source,
  }) {
    return MediaItem(
      id: song.id,
      title: song.title,
      artist: song.artistName,
      album: song.albumName,
      duration: song.duration == null
          ? null
          : Duration(seconds: math.max(0, song.duration!)),
      artUri: _sourceResolver.resolveArtUri(song),
      extras: navisResolvedPlaybackExtras(song: song, source: source),
    );
  }

  /// Resolves a song with the standard lock-caching → direct stream fallback.
  ///
  /// [transcodeOffset] opens a server transcode that far into the song (the
  /// resolver never lock-caches such a stream).
  Future<_PreparedQueueItem> _prepareSingleItem(
    SongsTableData song, {
    required bool preferLockCaching,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
    _PendingSeek? seekPreviewRequest,
  }) async {
    await (_cacheMaintenance ??= _maintainCacheBeforePlayback());
    final startupTrace = _activeStartupTrace;
    if (startupTrace?.songId == song.id) {
      startupTrace?.markOnce('sourceResolutionStart');
    }
    final effectivePreferLockCaching = _shouldPreferLockCachingForSong(
      song.id,
      preferLockCaching: preferLockCaching,
    );
    ResolvedPlaybackSource source;
    try {
      source = await _sourceResolver.resolveForSong(
        song,
        preferLockCaching: effectivePreferLockCaching,
        transcodeOffset: transcodeOffset,
        fastSeekBridge: fastSeekBridge,
      );
    } on PlaybackSourceUnavailableException {
      rethrow;
    } on Object catch (error, stackTrace) {
      if (!effectivePreferLockCaching) rethrow;
      _markSongLockCachingBypassed(song.id, reason: 'source resolution failed');
      AppLogger.warning(
        'Source resolution failed for song=${song.id} '
        'with lock-cached preference. Falling back to direct stream. '
        '$error\n$stackTrace',
      );
      source = await _sourceResolver.resolveForSong(
        song,
        preferLockCaching: false,
        transcodeOffset: transcodeOffset,
        fastSeekBridge: fastSeekBridge,
      );
    }
    final preview = seekPreviewRequest == null
        ? null
        : _takeSeekPreview(song, source, seekPreviewRequest);
    final item = _mediaItemForSong(song, source: source);
    _traceSourceResolved(song, source);
    if (startupTrace?.songId == song.id) {
      startupTrace?.sourceKind = source.kind.name;
      startupTrace?.markOnce('sourceResolutionComplete');
    }
    if (source.sidecarCacheFilePath != null) {
      // An offset source downloads the full, non-offset stream.
      _rememberSidecarSong(
        song,
        source.sidecarCacheFilePath!,
        source.sidecarStreamUri ?? source.uri ?? source.lockCachingStreamUri,
      );
    }
    _rememberRemoteRow(song);
    return _PreparedQueueItem(
      song: song,
      source: source,
      mediaItem: item,
      audioSource: _withReplayGain(
        preview?.request?.asAudioSource(
              tag: item,
              positionOffset: source.positionOffset,
            ) ??
            // A cast deck reads format and duration from the tag, which the
            // bare writer lacks (BE-37); it plays the stream URI, not the
            // writer. A complete rolling cache is a file, tagged already.
            (_player.isRemote &&
                    source.kind == PlaybackSourceKind.lockCachedStream
                ? source.asClonedAudioSource(tag: item)
                : _runningLockCacheSource(source) ??
                      source.asAudioSource(tag: item)),
        item,
      ),
    );
  }

  /// [onRetryLater] is called instead of logging a skip when the song may
  /// become playable again (offline, or no session yet).
  Future<_PreparedQueueItem?> _prepareSingleItemForQueueFill(
    SongsTableData song, {
    void Function()? onRetryLater,
  }) async {
    try {
      return await _prepareSingleItem(song, preferLockCaching: true);
    } on OperationCancelledException {
      rethrow;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Queue fill lock-cached source failed for song=${song.id}. '
        'Retrying with direct stream. $error\n$stackTrace',
      );
    }

    try {
      return await _prepareSingleItem(song, preferLockCaching: false);
    } on OperationCancelledException {
      rethrow;
    } on PlaybackSourceTemporarilyUnavailableException catch (error) {
      if (onRetryLater == null) {
        AppLogger.warning(
          'Queue fill source unavailable for song=${song.id}; skipping. '
          '$error',
        );
      }
      onRetryLater?.call();
      return null;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Queue fill source unavailable for song=${song.id}; skipping. '
        '$error\n$stackTrace',
      );
      return null;
    }
  }

  /// The song phase 1 loads together with the start song, or null: only on
  /// iOS, when a song follows and phase 2 will hand the native player at least
  /// that one (it fills the window after the start song).
  SongsTableData? _gaplessNextSong(
    List<SongsTableData> songs,
    int startIndex,
  ) => _isIosRuntime && _queueWindow.ahead > 0 && startIndex + 1 < songs.length
      ? songs[startIndex + 1]
      : null;

  /// Drops a prepared item that was never handed to the player.
  void _disposeUnattached(_PreparedQueueItem? item) {
    // ignore: experimental_member_use, reason: Drop an adopted response before native attachment.
    if (item?.audioSource case final StreamAudioSource source) source.dispose();
  }

  /// Phase 1 of two-phase queue replacement: resolve *only* the target song,
  /// set a single audio source on the player, and start playback immediately.
  /// Returns the list of all songs (for Phase 2) and the prepared start item.
  ///
  /// While phase 1 prepares the start item, the pending logical queue lets
  /// snapshots expose the requested order. Before the player is given the
  /// sources, the queue lists take over and hold the whole order.
  Future<_PreparedQueueItem?> _replaceQueuePhase1({
    required List<SongsTableData> songs,
    required int startIndex,
    required bool autoPlay,
    required bool persist,
    required int generation,
    required OperationToken token,
    Duration initialPosition = Duration.zero,
    bool preferLockCaching = true,
    // Open the start song's transcode this far into the song.
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
    // False once the request that asked for this reload is superseded: its
    // source is then dropped before it stops the playing song.
    bool Function()? isStillWanted,
    // A start source the caller already has (a completed sidecar file).
    _PreparedQueueItem? preparedStart,
    // Leave the song paused; the caller resumes it once it has landed.
    bool holdPlayback = false,
    bool restoring = false,
  }) async {
    _transportTrace.record(
      'queueFill',
      () => <String, Object?>{
        'phase': 'phase1Start',
        'requested': songs.length,
        'startIndex': startIndex,
      },
    );
    if (songs.isEmpty) {
      await _clearQueueInternal(persist: persist);
      return null;
    }

    final clampedIndex = startIndex.clamp(0, songs.length - 1);
    final startSong = songs[clampedIndex];
    _checkQueueWorkCurrent(token, generation);
    _isLoading = true;
    _loadingSongId = startSong.id;
    _setQueueReplacementMetadataAnchor(
      expectedIndex: clampedIndex,
      mediaItem: _mediaItemForSong(startSong),
    );
    _setCurrentMediaItem(_queueReplacementMetadataAnchor!.mediaItem);
    _emitSnapshot();
    final startupTrace = _activeStartupTrace;
    startupTrace?.markOnce('selectedSourcePreparationStart');

    // On iOS a queue that starts with a single native item cannot be joined
    // gaplessly to the song added after it, so the next song is resolved with
    // the start song and loaded with it. A failure just leaves one source.
    final nextSong = _gaplessNextSong(songs, clampedIndex);
    final nextFuture = nextSong == null
        ? null
        : _relinkedRows([nextSong])
              .then((rows) => _prepareSingleItemForQueueFill(rows.single))
              .then<_PreparedQueueItem?>(
                (item) => item,
                onError: (Object _) => null,
              );

    // Resolve the target song's playback source.
    _PreparedQueueItem startItem;
    if (preparedStart != null) {
      startItem = preparedStart;
    } else {
      try {
        startItem = await _prepareSingleItem(
          startSong,
          preferLockCaching: preferLockCaching,
          transcodeOffset: transcodeOffset,
          fastSeekBridge: fastSeekBridge,
        );
      } on PlaybackSourceUnavailableException {
        rethrow;
      } on Object catch (error, stackTrace) {
        if (!preferLockCaching) {
          rethrow;
        }
        AppLogger.warning(
          'Phase 1 lock-cached source failed for song=${startSong.id}. '
          'Retrying with direct stream. $error\n$stackTrace',
        );
        startItem = await _prepareSingleItem(
          startSong,
          preferLockCaching: false,
          transcodeOffset: transcodeOffset,
          fastSeekBridge: fastSeekBridge,
        );
      }
    }

    // The start song loads alone, before _queueItems holds the new queue, so
    // its level reads the neighbours from the incoming list.
    void stampStart() {
      if (replayGainInPipeline) {
        _stampReplayGainFor(
          [startItem],
          [for (final song in songs) song.albumId],
          at: clampedIndex,
        );
      }
    }

    stampStart();
    // Pause independently of stop so a hung native stop cannot stay audible.
    _checkQueueWorkCurrent(token, generation);
    if (isStillWanted != null && !isStillWanted()) {
      // ignore: experimental_member_use, reason: Drop an adopted response before native attachment.
      if (startItem.audioSource case final StreamAudioSource source) {
        source.dispose();
      }
      throw OperationCancelledException();
    }
    _cancelCrossfade();
    // Taken while the player still holds the old queue at its place; kept only
    // once this song is listed.
    final replaced = _replacementNote(songs);
    // #670: nothing audible plays from a loading or idle deck, and just_audio's
    // pause waits for the load: it would time out and the recovery would cancel
    // the writer the load is reading. stop() still clears playing. Buffering
    // may still hold an audible position: pause it.
    bool audible(NavisPlayer deck) => switch (deck.processingState) {
      ProcessingState.loading || ProcessingState.idle => false,
      _ => true,
    };
    try {
      if (audible(_player)) {
        await _runTimedPlayerOperation(
          generation: generation,
          operation: 'replace queue phase 1 pause',
          action: _player.pause,
          songId: startSong.id,
          timeout: _playerControlTimeout,
        );
      }
      final deck = _crossfadePlayer;
      if (deck != null && audible(deck)) {
        await _runTimedPlayerOperation(
          generation: generation,
          operation: 'replace queue phase 1 pause deck',
          action: deck.pause,
          songId: startSong.id,
          timeout: _playerControlTimeout,
        );
      }
      await _runTimedPlayerOperation(
        generation: generation,
        operation: 'replace queue phase 1 stop',
        action: _player.stop,
        songId: startSong.id,
        timeout: _playerResetTimeout,
      );
    } on PlaybackLoadTimeoutException {
      // Reset retired the hung deck and rebuilt an empty player. The selected
      // source has not failed: continue loading it on the replacement player.
      _checkQueueWorkCurrent(token, generation);
    }
    _broadcastPlaybackState();
    _emitSnapshot();

    if ((startItem.song.isExternal ||
            isExternalCatalogSource(id: startItem.song.id)) &&
        !startItem.source.isLocal) {
      // Android: the source the player will hold fetches the song, so the
      // origin is asked once. Registered first, so the stale-download cancel,
      // dispose and a reload of the same song see (and reuse) that fetch. A
      // direct stream (recovery, offset reload) warms with the two-byte
      // request, never through a registered source it will not use.
      _observeLockCacheForPrepared([startItem]);
      await _warmRemoteStream(
        startItem.source.uri ?? startItem.source.lockCachingStreamUri,
        songId: startItem.song.id,
        trigger: 'initial',
        lockCacheSource: _lockCacheSourceOf(startItem.audioSource),
        stillWanted: () =>
            !token.isCancelled && _isActiveLoadGeneration(generation),
      );
      startupTrace?.mark('remoteWarmupComplete');
    }

    _checkQueueWorkCurrent(token, generation);
    // A slow resolve of the next song must not delay this one: past the bound
    // the queue starts with one source and phase 2 appends the next song.
    var nextItem = nextFuture == null
        ? null
        : await nextFuture.timeout(
            _timeouts.nextSongPreload,
            onTimeout: () {
              // It finishes later and nothing will attach it.
              unawaited(nextFuture.then(_disposeUnattached));
              return null;
            },
          );
    if (nextItem != null) {
      _shareLockCacheSources(<_PreparedQueueItem>[
        startItem,
        nextItem,
      ], replacesQueue: true);
      // The successor was prepared before the new play order was known, so
      // its Smart neighbours came from the old queue; stamp it from the
      // incoming list (only iOS has a successor).
      if (replayGainInPipeline) {
        _stampReplayGainFor(
          [nextItem],
          [for (final song in songs) song.albumId],
          at: clampedIndex + 1,
        );
      }
    }
    _checkQueueWorkCurrent(token, generation);
    // The old queue is torn down only now: an aborted replacement keeps its
    // pending swaps (#692). The rebuilt queue holds fresh sources (#685).
    _fileSwapPending.clear();
    // Native index 0 must resolve to the selected occurrence as soon as
    // setAudioSources starts emitting events, including single-song loads.
    _smartNeighbours.clear();
    _tailReleaseFailures = 0;
    _tailReleaseRetryAt = null;
    // The whole queue is listed from here on, so whatever ends this load early
    // loses no song: the sources the player is given (an iOS preloaded next
    // song included) in [_queueItems], every other song deferred.
    void commitQueue() {
      final listed = 1 + (nextItem == null ? 0 : 1);
      _listQueue(
        items: [startItem.mediaItem, ?nextItem?.mediaItem],
        head: songs.take(clampedIndex).map(_deferredEntryFor).toList(),
        tail: songs.skip(clampedIndex + listed).map(_deferredEntryFor).toList(),
        // Overtaken, it still lists whole, but takes nothing that is coming.
        takesIncoming: _isActiveLoadGeneration(generation),
        restoredAt: restoring ? initialPosition : null,
      );
      if (_incoming == null) _pendingLogicalQueueSongs = songs;
    }

    // Closing saves the queue listed now: nothing lists itself after that.
    _abortLoadIfDisposing([startItem.audioSource, ?nextItem?.audioSource]);
    commitQueue();
    _replacedQueue = replaced;
    _setQueueReplacementMetadataAnchor(
      expectedIndex: clampedIndex,
      mediaItem: startItem.mediaItem,
    );
    _setCurrentMediaItem(startItem.mediaItem);
    _emitSnapshot();
    startupTrace?.mark('selectedSourceApplyStart');
    try {
      await _setAudioSourcesWithFallback(
        audioSources: <AudioSource>[
          startItem.audioSource,
          if (nextItem != null) nextItem.audioSource,
        ],
        preload: true,
        initialIndex: 0,
        initialPosition: initialPosition,
        generation: generation,
        songId: startSong.id,
        timeout: _loadTimeoutFor(startItem),
      );
      startItem = _heldItem(startItem);
    } on OperationCancelledException {
      rethrow;
    } on Object catch (error, stackTrace) {
      // A rebuilt player no longer holds the next song, so it goes back to the
      // deferred tail. After any other failure the player keeps it.
      if (!_player.audioSources.contains(nextItem?.audioSource)) {
        nextItem = null;
      }
      // Clear queue may have emptied the lists during the load. An overtaken
      // restore lists nothing again, nor does a load whose listing is gone:
      // what is listed now is newer (the queue it replaced came back), or is
      // itself back to unloaded.
      if (_hasQueue &&
          (_isActiveLoadGeneration(generation) ||
              !restoring &&
                  identical(_queueItems.firstOrNull, startItem.mediaItem))) {
        commitQueue();
      }
      _checkQueueWorkCurrent(token, generation);
      final seek = _pendingSeek;
      final retryColdSeek =
          error is PlaybackLoadTimeoutException &&
          _isDesktopRuntime &&
          initialPosition == Duration.zero &&
          seek != null &&
          !seek.isRemoteRecovery &&
          seek.songId == startSong.id &&
          seek.recoveryAttempts == 0;
      if (!retryColdSeek &&
          startItem.source.kind != PlaybackSourceKind.lockCachedStream) {
        rethrow;
      }
      _markSongLockCachingBypassed(
        startSong.id,
        reason: 'phase 1 queue apply failed',
      );
      if (retryColdSeek) {
        seek
          ..recoveryAttempts = 1
          ..stage = 'recovering';
        initialPosition = seek.position;
        _setCurrentMediaItem(startItem.mediaItem);
        if (await _shouldSeekViaTranscodeOffset(seek.position, seek, token)) {
          transcodeOffset = Duration(seconds: seek.position.inSeconds);
          seek.path = 'transcodeOffset';
        }
      }
      AppLogger.warning(
        'Phase 1 queue apply failed; preparing a fresh source. '
        '$error\n$stackTrace',
      );
      // The retired player disposes its attached AudioSources asynchronously.
      startItem = await _prepareSingleItem(
        startSong,
        preferLockCaching: false,
        transcodeOffset: transcodeOffset,
        fastSeekBridge: fastSeekBridge,
      );
      stampStart();
      _checkQueueWorkCurrent(token, generation);
      // The retry loads the start song alone.
      nextItem = null;
      commitQueue();
      if (songs.length > 1 || retryColdSeek) {
        _setQueueReplacementMetadataAnchor(
          expectedIndex: clampedIndex,
          mediaItem: startItem.mediaItem,
        );
      }
      if (retryColdSeek) _setCurrentMediaItem(startItem.mediaItem);
      await _setAudioSourcesWithFallback(
        audioSources: <AudioSource>[startItem.audioSource],
        preload: true,
        initialIndex: 0,
        initialPosition: initialPosition,
        generation: generation,
        songId: startSong.id,
        // A cold retry must outlive the first load's silent-body deadline.
        // This is still one bounded source retry, including offset startup.
        timeout: retryColdSeek
            ? _timeouts.seekProgress
            : _loadTimeoutFor(startItem),
      );
      startItem = _heldItem(startItem);
    }
    _checkQueueWorkCurrent(token, generation);
    startupTrace?.mark('selectedSourceApplyComplete');
    // Only now does the player hold the listed queue: nothing may cancel
    // between the listing and the load.
    await _syncNativeLoopMode();
    _checkQueueWorkCurrent(token, generation);

    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _setCurrentMediaItem(startItem.mediaItem);
    startItem.gaplessNext = nextItem;

    if (!holdPlayback &&
        (_latestExplicitTransportPlaying == true ||
            (autoPlay && _latestExplicitTransportPlaying != false))) {
      unawaited(_playWithFocusRecovery());
    } else {
      await _player.pause();
    }

    _observeLockCacheForPrepared([startItem, ?nextItem]);

    _broadcastPlaybackState();
    _emitSnapshot();

    return startItem;
  }

  /// Resolves [batch] and gives the player every playable source in one call,
  /// at its start ([before]) or end. The batch then moves from the deferred
  /// head or tail to [_queueItems] in the same step as that call succeeds,
  /// even for superseded work, so the lists always match the player. Returns
  /// the number of sources applied, and whether the fill ends here.
  ///
  /// With [keepUnavailable] a song that only cannot play for now stays
  /// deferred with every song beyond it, as in a release, and ends the fill.
  ///
  /// A timeout leaves the player in an uncertain state and is rethrown, as is
  /// cancellation. Any other failure skips the whole batch, matching the
  /// previous per-song skip semantics at batch granularity; a desktop keeps
  /// those songs stored until the songs are next saved (an edit, Shuffle, a
  /// gone song), and loads them when it reopens before that.
  Future<({int applied, bool ended})> _fillQueueBatch({
    required List<SongsTableData> batch,
    required bool before,
    required bool keepUnavailable,
    required List<String> skippedSongIds,
    required int generation,
    required OperationToken token,
    required String operation,
  }) async {
    _checkQueueWorkCurrent(token, generation);
    // Each resolution is independent and mostly waits on a database or file
    // check, so resolve the batch concurrently. Results keep queue order.
    final resolveWatch = Stopwatch()..start();
    // A relink may have landed since these rows were read.
    batch = await _relinkedRows(batch);
    var from = 0;
    var to = batch.length;
    Future<_PreparedQueueItem?> prepare(int i) =>
        _prepareSingleItemForQueueFill(
          batch[i],
          onRetryLater: !keepUnavailable
              ? null
              : before
              ? () => from = math.max(from, i + 1)
              : () => to = math.min(to, i),
        );
    var resolved = await Future.wait([
      for (var i = 0; i < batch.length; i++) prepare(i),
    ]);
    // A relink may have committed during the lookups and not reached the
    // player yet: the database knows where a song it cannot find went.
    final failed = [
      for (var i = from; i < to; i++)
        if (resolved[i] == null && !batch[i].isExternal) i,
    ];
    if (failed.isNotEmpty) {
      final rows = [for (final i in failed) batch[i]];
      final reread = await _relinkedRows(
        rows,
        await _libraryDao.attachedDatabase.songIdentityDao.getAliasesFor([
          for (final row in rows) row.id,
        ]),
      );
      batch = [...batch];
      for (var j = 0; j < failed.length; j++) {
        if (identical(reread[j], rows[j])) continue;
        batch[failed[j]] = reread[j];
        resolved[failed[j]] = await prepare(failed[j]);
      }
    }
    _queueFillResolveMs += resolveWatch.elapsedMilliseconds;
    final ended = to - from < batch.length;
    if (ended) {
      resolved.take(from).forEach(_disposeUnattached);
      resolved.skip(to).forEach(_disposeUnattached);
      if (from == to) return (applied: 0, ended: true);
      resolved = resolved.sublist(from, to);
      batch = batch.sublist(from, to);
    }
    final prepared = <_PreparedQueueItem>[];
    for (var j = 0; j < batch.length; j++) {
      final item = resolved[j];
      if (item == null) {
        skippedSongIds.add(batch[j].id);
        continue;
      }
      prepared.add(item);
    }
    _shareLockCacheSources(prepared);
    _checkQueueWorkCurrent(token, generation);
    void commit(List<_PreparedQueueItem> added, {bool keepStored = false}) {
      final items = added.map((item) => item.mediaItem);
      if (before) {
        _queueItems.insertAll(0, items);
        _deferredHead.length -= batch.length;
      } else {
        _queueItems.addAll(items);
        _deferredTail.removeRange(0, batch.length);
      }
      queue.add(List<MediaItem>.unmodifiable(_queueItems));
      final skipped = batch.length - added.length;
      if (skipped == 0) return;
      if (keepStored) {
        _savedQueueIds = _listedQueueIds;
      } else {
        _scheduleQueueItemsPersistence(context: 'songs skipped');
      }
      final anchor = _queueReplacementMetadataAnchor;
      if (before && anchor != null) {
        _setQueueReplacementMetadataAnchor(
          expectedIndex: anchor.expectedIndex - skipped,
          mediaItem: anchor.mediaItem,
        );
      }
      // Rows are counted in the shown queue: it leaves these songs out now.
      _emitSnapshot();
    }

    if (prepared.isEmpty) {
      commit(prepared);
      return (applied: 0, ended: ended);
    }
    final applyWatch = Stopwatch()..start();
    try {
      _queueFillBatches++;
      await _runTimedPlayerOperation(
        generation: generation,
        operation: operation,
        action: () {
          final sources = prepared
              .map((item) => item.audioSource)
              .toList(growable: false);
          return before
              ? _player.insertAudioSources(0, sources)
              : _player.addAudioSources(sources);
        },
        songId: prepared.first.song.id,
        reloadQueueOnTimeout: true,
        // A batch that succeeded is committed: list it, then let the
        // supersession check discard the fill.
        cancelAfterSuccess: false,
      );
      commit(prepared);
    } on PlaybackLoadTimeoutException catch (error) {
      _lastFailedSongId = error.songId ?? prepared.first.song.id;
      AppLogger.warning(
        'Queue fill "$operation" timed out for ${prepared.length} songs; '
        'aborting the uncertain player state.',
      );
      rethrow;
    } on OperationCancelledException {
      rethrow;
    } on Object catch (error, stackTrace) {
      // A superseded fill drops nothing: its songs stay deferred.
      _checkQueueWorkCurrent(token, generation);
      for (final item in prepared) {
        skippedSongIds.add(item.song.id);
        _markSongLockCachingBypassed(
          item.song.id,
          reason: 'queue fill batch failed',
        );
      }
      AppLogger.warning(
        'Queue fill "$operation" failed for ${prepared.length} songs; '
        'skipping the batch. $error\n$stackTrace',
      );
      final keepsStored = _isDesktopRuntime && keepUnavailable;
      if (keepsStored && _songsUnsaved) {
        await _saveQueueSongs('before songs are skipped');
        _checkQueueWorkCurrent(token, generation);
      }
      commit(
        const <_PreparedQueueItem>[],
        keepStored: keepsStored && !_songsUnsaved,
      );
      return (applied: 0, ended: ended);
    }
    _queueFillNativeMs += applyWatch.elapsedMilliseconds;
    _transportTrace.record(
      'queueFill',
      () => <String, Object?>{
        'phase': 'append',
        'operation': operation,
        'count': prepared.length,
        'firstSongId': prepared.first.song.id,
        'applyMs': applyWatch.elapsedMilliseconds,
      },
    );
    // Observe before the supersession check: the batch is already in the
    // player, so the registry must hold what it holds even if this fill is stale.
    _observeLockCacheForPrepared(prepared);
    // Stop ended this load while the player already held these songs: what was
    // published meanwhile named the wrong row.
    if (!_isLoading) _afterQueueEdit(context: 'fill after stop');
    _checkQueueWorkCurrent(token, generation);
    return (applied: prepared.length, ended: ended);
  }

  Future<void> _applyPreparedQueue(
    List<_PreparedQueueItem> prepared, {
    required int startIndex,
    required bool autoPlay,
    required int generation,
    int? asked,
  }) async {
    if (!_isActiveLoadGeneration(generation)) {
      throw OperationCancelledException();
    }
    _listQueue(
      items: [for (final entry in prepared) entry.mediaItem],
      start: startIndex,
    );
    await _clearDeferredTail();
    if (!_isActiveLoadGeneration(generation)) {
      throw OperationCancelledException();
    }

    final audioSources = prepared
        .map((entry) => entry.audioSource)
        .toList(growable: false);

    await _setAudioSourcesWithFallback(
      audioSources: audioSources,
      preload: navisShouldPreloadQueue(
        autoPlay: autoPlay,
        gaplessEnabled: _gaplessEnabled,
      ),
      initialIndex: startIndex,
      initialPosition: Duration.zero,
      generation: generation,
      songId: prepared[startIndex].song.id,
    );
    if (!_isActiveLoadGeneration(generation)) {
      throw OperationCancelledException();
    }
    await _clearInactiveDeckForQueueChange(
      generation: generation,
      songId: prepared[startIndex].song.id,
    );

    if (!_isActiveLoadGeneration(generation)) {
      throw OperationCancelledException();
    }
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _setCurrentMediaItem(_queueItems[startIndex]);

    // IMPORTANT: Do NOT await _player.play() here.  play() returns a Future
    // that only completes when playback finishes or is interrupted.  Awaiting
    // it inside a _runSerialized block would deadlock all subsequent serialized
    // operations (pause, seek, skip, queue mutations) until the track ends.
    // A Pause or Stop newer than the edit that asked for this queue wins.
    // Clear and Stop before it leave "not playing" too, so both are checked.
    if (autoPlay &&
        (asked == null ||
            _isCurrentTransportIntent(asked) ||
            _latestExplicitTransportPlaying != false)) {
      unawaited(_playWithFocusRecovery());
    } else {
      await _player.pause();
    }
  }

  Future<void> _setAudioSourcesWithFallback({
    required List<AudioSource> audioSources,
    required bool preload,
    required int initialIndex,
    required Duration initialPosition,
    int generation = 0,
    String? songId,
    Duration? timeout,
  }) async {
    // A new load replaces the failed source, even one left unprepared.
    _loadedSourceFailed = false;
    _loadedSourceApplied = false;
    _failedAfterApply = false;
    _standIn = null;
    const operations = <String>[
      'active queue apply',
      'active queue apply retry',
      'active queue apply final retry',
    ];
    Future<Duration?> apply() => _player.setAudioSources(
      audioSources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
    );
    _abortLoadIfDisposing(audioSources);
    _tracedNativeIndex = null;
    _tracedCurrentSong = null;
    _transportTrace.record(
      'setAudioSources',
      () => <String, Object?>{
        'count': audioSources.length,
        'initialIndex': initialIndex,
        'initialPositionMs': initialPosition.inMilliseconds,
        'songId': songId,
        'preload': preload,
      },
    );
    final startSource = audioSources.elementAtOrNull(initialIndex);
    final startItem = startSource is IndexedAudioSource
        ? _mediaItemOfSource(startSource)
        : null;
    var unlevelled = false;
    try {
      _sourceAppliesInFlight++;
      try {
        for (var attempt = 0; attempt < operations.length; attempt++) {
          // A player with no sources yet, or one whose rebuild write never
          // landed, takes the level of the song this load starts at before it
          // can sound: a superseded load writes no level afterwards.
          final isUnlevelled = identical(_player, _unlevelledPlayer);
          if (isUnlevelled || _player.sequence.isEmpty) {
            final player = _player;
            if (startItem != null) {
              _reloadingItem = startItem;
              await _writeActiveVolume().timeout(_playerResetTimeout);
            } else if (isUnlevelled) {
              await player.setVolume(0).timeout(_playerResetTimeout);
            }
            if (isUnlevelled) {
              unlevelled = true;
              _unlevelledPlayer = null;
            }
            _abortLoadIfDisposing(audioSources);
          }
          // Per attempt: a DSP rebuild can move the cut out of the pipeline.
          if (startItem != null) _lowerHeldGain(startItem);
          try {
            if (generation > 0) {
              await _runTimedPlayerOperation(
                generation: generation,
                operation: operations[attempt],
                timeout: timeout,
                action: apply,
                songId: songId,
                extendWhileDownloading: preload,
                // Poll cancellation with hardCap == initial for offset loads.
                fixedLoadDeadline:
                    _isDesktopRuntime && initialPosition != Duration.zero,
              );
            } else {
              await apply();
            }
            break;
          } on Object catch (error, stackTrace) {
            if (attempt == operations.length - 1) rethrow;
            if (!_isAndroidDspRecoverableFailure(error)) rethrow;
            AppLogger.warning(
              attempt == 0
                  ? 'Android DSP initialization failed during queue apply. '
                        'Rebuilding the player without the failed DSP stage and retrying. '
                        '$error\n$stackTrace'
                  : 'Android DSP fallback retry failed again. Rebuilding a plain player '
                        'instance and retrying one final time. '
                        '$error\n$stackTrace',
            );
            await _rebuildPlayerAfterDspFailure(error);
          }
        }
      } finally {
        _sourceAppliesInFlight--;
      }
      // Dispose began during the apply: its snapshot of writers predates these.
      _abortLoadIfDisposing(audioSources);
      _loadedSourceApplied = true;
      // An overtaken load lands nothing of the queue listed now.
      if (_isActiveLoadGeneration(generation)) {
        _unlandedRow = null;
        _replacedQueue = null;
      }
      final restore = _restoreActivePlayerVolume();
      await (unlevelled ? restore.timeout(_playerResetTimeout) : restore);
    } on OperationCancelledException {
      await _levelSupersededSource();
      rethrow;
    } finally {
      if (identical(_reloadingItem, startItem)) _reloadingItem = null;
    }
  }

  /// Sources resolved or applied after disposal began are outside its writer
  /// snapshot, and nobody else would stop their downloads: close them and end
  /// the load as cancelled (#720).
  void _abortLoadIfDisposing(List<AudioSource> audioSources) {
    if (!_disposeHandlerStarted) return;
    for (final source in audioSources) {
      // ignore: experimental_member_use, reason: as above.
      final writer = _lockCacheSourceOf(source);
      if (writer == null) continue;
      writer.onDownloadStart = null;
      unawaited(writer.close());
    }
    throw OperationCancelledException();
  }

  /// Waits, up to [NavisPlaybackTimeouts.remoteLoad], for the server to answer
  /// a request for the first bytes of a remote song's stream. A server that
  /// fetches a remote song on its first play (Octo-Fiesta) sends nothing
  /// until the whole file has arrived; players give up on such a silent
  /// connection long before that (ExoPlayer after 8 s, through the lock-cache
  /// proxy too), while once the server has the file it answers at once.
  /// Failures are left to the player's own load; a newer command
  /// ([stillWanted] turning false) ends the wait at once. A song whose
  /// prefetch is in flight ([_remotePrefetch]) is joined, never requested a
  /// second time: the server keeps fetching after a disconnect and does not
  /// de-duplicate, so a second request would start a parallel fetch. A
  /// [stillWanted] that turns false ends only this wait, not the prefetch.
  /// Returns the outcome: answered, error, timeout or superseded.
  Future<String> _warmRemoteStream(
    Uri? uri, {
    required String songId,
    required String trigger,
    required bool Function() stillWanted,
    // Android: the source the player holds for the song (identity, never a
    // lookup by song id: a direct stream must not warm through another).
    // ignore: experimental_member_use, reason: as above.
    LockCachingAudioSource? lockCacheSource,
    HttpClient? client,
    // Desktop: the cold target, waited on through its sidecar download.
    MediaItem? sidecarItem,
    // Desktop: swaps the finished sidecar file into the queue; whether it did.
    Future<bool> Function()? sidecarSwap,
  }) async {
    // Desktop: the warm does not make the song servable (the origin keeps
    // nothing after a 2-byte request), so mpv's own request would fetch it a
    // second time; the sidecar download is the one fetch (#681, #692). Without
    // a sidecar to wait on, as in 1.5.1, nothing is warmed.
    final sidecarWait = _isDesktopRuntime ? _sidecarWaitFor(sidecarItem) : null;
    if ((_isDesktopRuntime && sidecarWait == null) ||
        uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return 'skipped';
    }
    final elapsed = Stopwatch()..start();
    // Disposal ends every wait: the connection closes with the handler.
    final callerWants = stillWanted;
    stillWanted = () => !_disposeHandlerStarted && callerWants();
    if (sidecarWait != null) {
      return await _waitForSidecar(
        sidecarItem!,
        sidecarWait,
        songId: songId,
        trigger: trigger,
        stillWanted: stillWanted,
        swap: sidecarSwap,
        elapsed: elapsed,
      );
    }
    final prefetch = _remotePrefetch;
    if (trigger != 'prefetch' &&
        prefetch != null &&
        prefetch.songId == songId &&
        (!prefetch.done || _remoteSettling.containsKey(songId))) {
      _transportTrace.record(
        'remoteWarm',
        () => <String, Object?>{
          'phase': 'join',
          'songId': songId,
          'trigger': trigger,
          'startedBy': 'prefetch',
          'ageMs': prefetch.age.elapsedMilliseconds,
          if (prefetch.done) 'outcome': prefetch.outcome,
        },
      );
      // An answered prefetch is a finished join: a request of our own within
      // seconds of its answer makes the origin fetch the song again.
      while (!prefetch.done && stillWanted()) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return prefetch.done ? prefetch.outcome! : 'superseded';
    }
    // Android: the song's own lock-cache source fetches it (one request that
    // is also the full download). `prefetch()` joins a fetch in flight, starts
    // one otherwise, resolves at the response headers and is a no-op for a
    // finished file. A superseded wait leaves the fetch running: the server
    // keeps fetching anyway, and the player later joins it.
    final lockCache = trigger == 'prefetch' ? null : lockCacheSource;
    _transportTrace.record(
      'remoteWarm',
      () => <String, Object?>{
        'phase': lockCache?.isDownloading == true ? 'join' : 'start',
        'songId': songId,
        'trigger': trigger,
        if (lockCache != null) 'startedBy': 'lockCache',
      },
    );
    if (lockCache == null) {
      client ??= HttpClient();
      client.connectionTimeout = _timeouts.remoteLoad;
    }
    int? status;
    Object? failure;
    final answered = lockCache != null
        ? lockCache.prefetch()
        : () async {
            final request = await client!.getUrl(uri);
            request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
            final response = await request.close();
            status = response.statusCode;
            await response.firstWhere((chunk) => chunk.isNotEmpty);
          }();
    var done = false;
    unawaited(
      answered.then<void>(
        (_) => done = true,
        onError: (Object error) {
          done = true;
          failure = error;
          AppLogger.debug('Remote stream warm-up ended: ${error.runtimeType}');
        },
      ),
    );
    while (!done && stillWanted() && elapsed.elapsed < _timeouts.remoteLoad) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    client?.close(force: true);
    final outcome = done
        ? (failure != null || (status ?? 0) >= 400 ? 'error' : 'answered')
        : !stillWanted()
        ? 'superseded'
        : 'timeout';
    _transportTrace.record(
      'remoteWarm',
      () => <String, Object?>{
        'phase': 'end',
        'songId': songId,
        'trigger': trigger,
        'elapsedMs': elapsed.elapsedMilliseconds,
        'outcome': outcome,
        if (status != null) 'httpStatus': status,
        if (failure != null) 'error': '${failure.runtimeType}',
      },
    );
    return outcome;
  }

  /// Desktop: the sidecar download that makes the cold remote [item] a file:
  /// its song, origin URI and cache path. Null off desktop or without them.
  /// The navigation mute and the wait both stand on this one predicate. The
  /// entry the player is on (Previous restarting it, a tap on its row) is
  /// never waited on: it needs no swap and plays at once.
  (SongsTableData, Uri, String)? _sidecarWaitFor(MediaItem? item) {
    final path = item?.extras?['sidecarCacheFilePath'] as String?;
    final song = item == null ? null : _sidecarSongsById[item.id];
    final uri = _sidecarStreamUris[path];
    return !_isDesktopRuntime ||
            _remoteDeck ||
            item == null ||
            _queueItems.indexWhere((entry) => identical(entry, item)) ==
                _player.currentIndex ||
            path == null ||
            path.isEmpty ||
            song == null ||
            uri == null
        ? null
        : (song, uri, path);
  }

  /// Desktop twin of the warm: the navigation waits on the target's sidecar
  /// download instead of racing mpv against it (Octo-Fiesta fetches a cold
  /// song once per request and answers only when it has the file; a second
  /// request within ~2 s of its first answer fetches it again). Starts or
  /// joins the download, then ends with: complete (the finished file replaced
  /// the queued stream through [swap]), answered (the first chunk is at least
  /// [desktopRefetchGuard] old, or the download ended with a file the queue
  /// could not take), error (the download ended with no file), timeout (no
  /// first chunk within `remoteLoad`) or superseded.
  Future<String> _waitForSidecar(
    MediaItem item,
    (SongsTableData, Uri, String) wait, {
    required String songId,
    required String trigger,
    required bool Function() stillWanted,
    required Future<bool> Function()? swap,
    required Stopwatch elapsed,
  }) async {
    final (song, streamUri, path) = wait;
    final sidecar = _sidecarDownloader;
    final joined = sidecar.activeCacheFilePath == path;
    _transportTrace.record(
      'remoteWarm',
      () => <String, Object?>{
        'phase': joined ? 'join' : 'start',
        'songId': songId,
        'trigger': trigger,
        'startedBy': 'sidecar',
      },
    );
    if (!joined) _startSidecarDownload(item, song, streamUri, path);
    String end(String outcome) {
      _transportTrace.record(
        'remoteWarm',
        () => <String, Object?>{
          'phase': 'end',
          'songId': songId,
          'trigger': trigger,
          'startedBy': 'sidecar',
          'elapsedMs': elapsed.elapsedMilliseconds,
          'outcome': outcome,
        },
      );
      return outcome;
    }

    // ETA at which a download is waited on to completion past the guard, and
    // the most that wait adds.
    const finishWindow = Duration(seconds: 5);
    Duration? chunkAt;
    var swapTried = false;
    while (true) {
      if (!stillWanted()) return end('superseded');
      final active = sidecar.activeCacheFilePath == path;
      final onDisk = _sidecarFileComplete(path);
      if (onDisk && !swapTried && _fileSwapPending.contains(songId)) {
        swapTried = true;
        chunkAt ??= elapsed.elapsed;
        try {
          if (swap != null && await swap()) return end('complete');
        } on OperationCancelledException {
          end('superseded');
          rethrow;
        } on Object catch (error) {
          // The stream still plays: a failed swap never fails the navigation.
          AppLogger.debug('Sidecar swap before navigation failed: $error');
        }
        continue;
      }
      if (!active && !onDisk) return end('error');
      final received = sidecar.activeReceivedBytes ?? 0;
      if (chunkAt == null && (onDisk || (active && received > 0))) {
        chunkAt = elapsed.elapsed;
      }
      if (chunkAt == null) {
        if (elapsed.elapsed >= _timeouts.remoteLoad) return end('timeout');
      } else {
        final since = elapsed.elapsed - chunkAt;
        if (since >= desktopRefetchGuard) {
          final total = sidecar.activeTotalBytes;
          final rate = sidecar.activeBytesPerSecond;
          final finishing =
              active &&
              total != null &&
              rate != null &&
              rate > 0 &&
              (total - received) / rate <= finishWindow.inSeconds;
          if (!finishing || since >= desktopRefetchGuard + finishWindow) {
            return end('answered');
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// The lock-cache writer behind [source], a follower's leader included.
  // ignore: experimental_member_use, reason: as above.
  LockCachingAudioSource? _lockCacheSourceOf(AudioSource? source) =>
      switch (source) {
        // ignore: experimental_member_use, reason: as above.
        final LockCachingAudioSource writer => writer,
        LockCacheFollowerSource(:final leader) => leader,
        _ => null,
      };

  /// The origin stream URI of the song at native index [index] when it is a
  /// cold remote song: a remote catalogue song that is not a file, not
  /// downloaded or rolling-cached, with an http(s) source. Navigation and the
  /// next-song prefetch share this one predicate.
  Uri? _coldRemoteUriAt(int index, String songId) {
    final item = index < 0 ? null : _queueItems.elementAtOrNull(index);
    if (item == null ||
        !(isExternalCatalogSource(id: songId) ||
            _remoteRows.containsKey(songId)) ||
        item.extras?['sourceKind'] == PlaybackSourceKind.file.name ||
        _cacheCompleted(songId) ||
        _lockCacheFileComplete(item)) {
      return null;
    }
    final uri = switch (_player.audioSources.elementAtOrNull(index)) {
      UriAudioSource(:final uri) => uri,
      // Navis uses the vendored lock-cache primitive for remote sources.
      // ignore: experimental_member_use
      LockCachingAudioSource(:final uri) => uri,
      LockCacheFollowerSource(:final leader) => leader.uri,
      _ => null,
    };
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
        ? uri
        : null;
  }

  /// The native load deadline for a queue starting at [item].
  Duration _loadTimeoutFor(_PreparedQueueItem item) =>
      (item.song.isExternal || isExternalCatalogSource(id: item.song.id)) &&
          !item.source.isLocal
      ? _timeouts.remoteLoad
      : _playerLoadTimeout;

  /// Gives a rebuilt or freshly sourced player its volume: the user volume,
  /// plus the current song's ReplayGain. A queue load that has not applied
  /// its source yet keeps the old song's gain: the old song may still be
  /// audible, and the new song's gain waits for its own source.
  Future<void> _restoreActivePlayerVolume() => _writeActiveVolume();

  NavisDspRecovery _dspRecoveryFor(Object error) => navisDspRecoveryFor(
    error,
    isAndroidRuntime: _debugAndroidRuntime ?? _isAndroidRuntime,
    floatOutputEnabled: _floatOutputEnabled,
    equalizerEnabled: _equalizerPipelineEnabled,
  );

  bool _isAndroidDspRecoverableFailure(Object error) =>
      _dspRecoveryFor(error) != NavisDspRecovery.none;

  Future<void> _rebuildPlayerAfterDspFailure(Object error) =>
      switch (_dspRecoveryFor(error)) {
        NavisDspRecovery.withoutFloatOutput =>
          _rebuildPlayerWithoutFloatOutput(),
        _ => _rebuildPlayerWithoutEqualizer(),
      };

  /// Whether a failure reported by [failedPlayer]'s error stream gets a DSP
  /// recovery: something is left to drop, and this player is not itself the
  /// product of a DSP recovery. Otherwise it takes the ordinary handling.
  bool _canRecoverLateDspFailure(Object error, NavisPlayer failedPlayer) =>
      !_remoteDeck &&
      _radioStation == null &&
      !identical(_dspRecoveredPlayer, failedPlayer) &&
      _isAndroidDspRecoverableFailure(error);

  /// A DSP or float failure that arrived through [failedPlayer]'s error stream
  /// instead of an apply catch site. One failure gets one rebuild: a failure of
  /// a player that was already replaced (the catch site got there first) is
  /// stale, and one that lands mid-load waits for the load end, where the
  /// load's own catch site may have rebuilt already. The rebuilt player then
  /// reloads the queue where it stopped; the listener sees nothing.
  Future<void> _recoverFromLateDspFailure(
    Object error,
    NavisPlayer failedPlayer,
  ) async {
    if (!_canRecoverLateDspFailure(error, failedPlayer)) return;
    if (!identical(_player, failedPlayer)) {
      return;
    }
    if (_isLoading) {
      _lateDspFailure = (error: error, player: failedPlayer);
      return;
    }
    // In the lane, so queue commands wait for the rebuild and reload. The
    // callers never await this: the load end submits it from lane work.
    await _queueLane.fill((token) async {
      if (token.isCancelled ||
          _disposeHandlerStarted ||
          !identical(_player, failedPlayer) ||
          !_canRecoverLateDspFailure(error, failedPlayer)) {
        return;
      }
      if (_isLoading) {
        _lateDspFailure = (error: error, player: failedPlayer);
        return;
      }
      // Before the capture: it can move the current song and index.
      _cancelCrossfade();
      final playingSongId = _currentMediaItem?.id;
      // A player that does not hold the listed queue (a late failure of a song
      // that never joined it) does not say where that queue is.
      final listed = _queueUnheld ? _currentQueueRestorePoint().capture : null;
      final capture = (
        index: listed == null ? failedPlayer.currentIndex : listed.index,
        position: listed?.position ?? failedPlayer.position,
        playing: _requestedPlaying,
      );
      try {
        await _rebuildPlayerAfterDspFailure(error);
      } on Object catch (error, stackTrace) {
        // The reload writes the volume again and loads only if it lands.
        AppLogger.warning('DSP rebuild failed: $error\n$stackTrace');
      }
      if (_disposeHandlerStarted) return;
      await _reloadQueueAfterTimeout(
        capture,
        playingSongId: playingSongId,
        token: token,
      );
    });
  }

  Future<void> _rebuildPlayerWithoutEqualizer() => _rebuildPlayer(
    via: 'equalizer',
    equalizer: false,
    beforeBuild: () {
      _emitEqualizerState(
        const EqualizerStateMessage(
          enabled: false,
          reason: 'EQ was bypassed because the audio engine could not initialize it.',
        ),
      );
    },
  );

  /// Float PCM output failed past the native 16-bit fallback (#1428): rebuild
  /// with 16-bit output. The EQ stays on and no state message is posted; the
  /// listener sees nothing but an anomaly entry.
  Future<void> _rebuildPlayerWithoutFloatOutput() => _rebuildPlayer(
    via: 'floatOutput',
    equalizer: _equalizerPipelineEnabled,
    beforeBuild: () => _floatOutputEnabled = false,
  );

  Future<void> _rebuildPlayer({
    required String via,
    required bool equalizer,
    required void Function() beforeBuild,
  }) async {
    if (_remoteDeck) return; // a remote deck has no local DSP to bypass
    _anomalies.event('reload', {'via': via});
    final previousPlayer = _player;
    final previousLoopMode = previousPlayer.loopMode;

    final previousInactiveDeck = _crossfadePlayer;

    _equalizerPipelineEnabled = equalizer;
    beforeBuild();
    _silenceAbandonedPlayer(previousPlayer);
    if (previousInactiveDeck != null) {
      _silenceAbandonedPlayer(previousInactiveDeck);
    }
    await _disposePlayerListeners();
    // Disposal owns both decks from here; a new one would leak.
    if (_disposeHandlerStarted) return;
    // A deck built while the listeners cancelled is replaced below.
    final built = _crossfadePlayer;
    if (built != null && !identical(built, previousInactiveDeck)) {
      unawaited(_disposeAbandonedPlayer(built));
    }
    _crossfadePlayer = null;
    _player = _buildAudioPlayer(enableEqualizer: equalizer);
    // Set before the awaits below, so a failure that lands meanwhile is budgeted.
    _dspRecoveredPlayer = _player;
    _wirePlayerListeners();
    _rebindRadioMetadataServiceToActivePlayer();

    try {
      // Throws on a hung write: the caller must not load a player whose level
      // is unknown.
      _unlevelledPlayer = _player;
      await _restoreActivePlayerVolume().timeout(_playerResetTimeout);
      _unlevelledPlayer = null;
      try {
        await _applyAdjustmentsToPlayer(
          _player,
          _appliedAdjustments,
        ).timeout(_playerResetTimeout);
        await _player
            .setLoopMode(previousLoopMode)
            .timeout(_playerResetTimeout);
      } on Object catch (error, stackTrace) {
        AppLogger.warning(
          'Failed to restore the rebuilt player state: $error\n$stackTrace',
        );
      }
    } finally {
      unawaited(_disposeAbandonedPlayer(previousPlayer));
      if (previousInactiveDeck != null) {
        unawaited(_disposeAbandonedPlayer(previousInactiveDeck));
      }
      if (_crossfadeEnabled && !_disposeHandlerStarted) {
        // A settings change may have built one meanwhile.
        _crossfadePlayer ??= _newCrossfadePlayer();
      }
    }
  }

  /// Maps a requested occurrence past rows the DAO could no longer resolve.
  int _startIndexAfterRowResolution(
    List<String> ids,
    int startIndex,
    List<SongsTableData> songs,
  ) {
    if (songs.isEmpty) return 0;
    final available = songs.map((song) => song.id).toSet();
    final beforeSelection = ids
        .take(startIndex.clamp(0, ids.length - 1))
        .where((id) => available.contains(id.trim()))
        .length;
    return beforeSelection.clamp(0, songs.length - 1);
  }

  int _admitQueueReplacement(
    List<String> ids, {
    required int startIndex,
    required bool autoPlay,
    required bool inPlayOrder,
    List<String>? originalOrder,
    List<SongsTableData>? suppliedRows,
  }) {
    final start = ids.isEmpty ? 0 : startIndex.clamp(0, ids.length - 1);
    var modes = inPlayOrder ? _incoming?.modes : _newQueueModes(originalOrder);
    // Repeat pressed while this tapped song was being saved.
    if (_incoming?.pressedRepeat case final pressed?
        when modes != null &&
            ids.isNotEmpty &&
            _savingSelection &&
            ids[start] == _canonicalSongId(_loadingSongId!)) {
      modes = (
        shuffled: modes.shuffled,
        originalOrder: modes.originalOrder,
        repeat: pressed,
      );
    }
    final incoming = _IncomingQueue(over: _listedPlace, modes: modes);
    // Not the same selection read again (modes pressed stay with that one).
    if (!inPlayOrder) _endIncomingReads(sameQueue: false);
    _cancelCrossfade();
    _navigationIntent.reset();
    _pendingLogicalQueueSongs = suppliedRows;
    _admitLoadIntent(shouldPlay: autoPlay);
    if (ids.isNotEmpty) {
      _navigationIntent.select(start);
      _acceptStartupSelection(
        ids[start],
        isExternal: isExternalCatalogSource(
          id: ids[start],
          apiIsExternal: suppliedRows?[start].isExternal ?? false,
        ),
      );
    }
    final generation = _supersedeQueueWork(
      isLoading: ids.isNotEmpty,
      loadingSongId: ids.isEmpty ? null : ids[start],
      pendingLogicalQueueSongIds: ids.length > 1 ? ids : null,
      incoming: incoming,
    );
    if (ids.isNotEmpty) _incomingReads = Completer<bool>();
    return generation;
  }

  /// Ends a replacement that has nothing to list: the old queue stays, or
  /// comes back from under a song that never started.
  void _abandonQueueReplacement(int generation, {String? loadingSongId}) {
    if (_isActiveLoadGeneration(generation) && !_player.playing) {
      _dropFailedLoadPlay();
    }
    if (_restoreReplacedQueue(generation, loadingSongId: loadingSongId)) return;
    _completeQueueLoad(generation, loadingSongId: loadingSongId, failed: true);
  }

  Future<T> _admittedRead<T>(int generation, Future<T> Function() read) async {
    try {
      return await read();
    } on Object {
      _abandonQueueReplacement(generation);
      rethrow;
    }
  }

  /// [inPlayOrder] is for reloading the current queue (failure recovery):
  /// the songs are already in play order and are never shuffled again.
  Future<void> _replaceQueueIds(
    List<String> songIds, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    required bool inPlayOrder,
    List<String>? originalOrder,
  }) async {
    final canonicalIds = songIds.map(_canonicalSongId).toList(growable: false);
    final ranks = originalOrder?.map(_canonicalSongId).toList();
    final admittedGeneration = _admitQueueReplacement(
      canonicalIds,
      startIndex: startIndex,
      autoPlay: autoPlay,
      inPlayOrder: inPlayOrder,
      originalOrder: ranks,
    );
    if (canonicalIds.isNotEmpty) {
      final selected =
          canonicalIds[startIndex.clamp(0, canonicalIds.length - 1)];
      final song = await _admittedRead(
        admittedGeneration,
        () => _libraryDao.getSongById(selected),
      );
      if (!_isActiveLoadGeneration(admittedGeneration)) {
        _queueDropReason = 'superseded';
        return;
      }
      if (song != null) {
        _setQueueReplacementMetadataAnchor(
          expectedIndex: _navigationIntent.desiredIndex ?? 0,
          mediaItem: _mediaItemForSong(song),
        );
        _setCurrentMediaItem(_queueReplacementMetadataAnchor!.mediaItem);
        _emitSnapshot();
      }
    }
    final expansion = await _admittedRead(
      admittedGeneration,
      () => _expandMatchFlowIds(
        canonicalIds,
        startIndex: startIndex,
        expandMatchFlows: expandMatchFlows,
      ),
    );
    if (!_isActiveLoadGeneration(admittedGeneration)) {
      _queueDropReason = 'superseded';
      return;
    }
    final orderedIds = expansion.songIds;
    final orderedStart = expansion.startIndex;
    await _runQueueReplacement(
      songIds: orderedIds,
      startIndex: orderedStart,
      autoPlay: autoPlay,
      context: 'replaceQueue',
      resolve: () async {
        final songs = await _libraryDao.getSongsByIds(orderedIds);
        return (
          songs,
          _startIndexAfterRowResolution(orderedIds, orderedStart, songs),
        );
      },
      recover: ({required startIndex, required autoPlay}) => _replaceQueueIds(
        orderedIds,
        startIndex: startIndex,
        autoPlay: autoPlay,
        expandMatchFlows: false,
        inPlayOrder: true,
      ),
    );
  }

  /// [inPlayOrder] as for [_replaceQueueIds].
  Future<void> _replaceQueueRows(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    required bool inPlayOrder,
    List<String>? originalOrder,
  }) async {
    // Whole-entity playback retains supplied remote sources even when they
    // have since been matched to a local identity.
    final canonicalIds = navisQueueSourceIds(
      songs,
      canonicalize: _canonicalSongId,
    );
    final hasExternalSource = songs.any((song) => song.isExternal);
    final admittedGeneration = _admitQueueReplacement(
      canonicalIds,
      startIndex: startIndex,
      autoPlay: autoPlay,
      inPlayOrder: inPlayOrder,
      originalOrder: hasExternalSource
          ? originalOrder
          : originalOrder?.map(_canonicalSongId).toList(),
      suppliedRows: songs,
    );
    // Mixed-source queues keep every row, including a retired local identity;
    // ID-based expansion or rereading could replace the remote source.
    final hasRetiredIdentity =
        !hasExternalSource &&
        Iterable<int>.generate(songs.length)
            .any((index) => canonicalIds[index] != songs[index].id);
    if (hasRetiredIdentity) {
      final canonicalSongs = await _admittedRead(
        admittedGeneration,
        () => _libraryDao.getSongsByIds(canonicalIds),
      );
      if (!_isActiveLoadGeneration(admittedGeneration)) {
        _queueDropReason = 'superseded';
        return;
      }
      if (canonicalSongs.isEmpty) {
        _abandonQueueReplacement(admittedGeneration);
        return;
      }
      await _replaceQueueRows(
        canonicalSongs,
        startIndex: _startIndexAfterRowResolution(
          canonicalIds,
          startIndex,
          canonicalSongs,
        ),
        autoPlay: _latestExplicitTransportPlaying ?? autoPlay,
        expandMatchFlows: expandMatchFlows,
        // The same selection: modes pressed during the reads stay with it.
        inPlayOrder: inPlayOrder || _incoming?.modes != null,
        originalOrder: originalOrder
            ?.map(_canonicalSongId)
            .toList(growable: false),
      );
      return;
    }
    if (expandMatchFlows && songs.isNotEmpty && !hasExternalSource) {
      final (
        expansion,
        expandedSongs,
      ) = await _admittedRead(admittedGeneration, () async {
        final expansion = await _expandMatchFlowIds(
          songs.map((song) => song.id).toList(growable: false),
          startIndex: startIndex,
          expandMatchFlows: true,
        );
        return (expansion, await _libraryDao.getSongsByIds(expansion.songIds));
      });
      if (!_isActiveLoadGeneration(admittedGeneration)) {
        _queueDropReason = 'superseded';
        return;
      }
      if (expandedSongs.isEmpty) {
        _abandonQueueReplacement(admittedGeneration);
        return;
      }
      await _replaceQueueRows(
        expandedSongs,
        startIndex: _startIndexAfterRowResolution(
          expansion.songIds,
          expansion.startIndex,
          expandedSongs,
        ),
        autoPlay: _latestExplicitTransportPlaying ?? autoPlay,
        expandMatchFlows: false,
        inPlayOrder: inPlayOrder || _incoming?.modes != null,
        originalOrder: originalOrder,
      );
      return;
    }
    if (!_isActiveLoadGeneration(admittedGeneration)) {
      _queueDropReason = 'superseded';
      return;
    }
    final orderedSongs = songs;
    final orderedStart = startIndex;
    await _runQueueReplacement(
      songIds: orderedSongs.map((song) => song.id).toList(growable: false),
      startIndex: orderedStart,
      autoPlay: autoPlay,
      context: 'replaceQueueWithData',
      clearEmptyRows: orderedSongs.isEmpty,
      resolve: () => (orderedSongs, orderedStart),
      recover: ({required startIndex, required autoPlay}) => _replaceQueueRows(
        orderedSongs,
        startIndex: startIndex,
        autoPlay: autoPlay,
        expandMatchFlows: false,
        inPlayOrder: true,
      ),
    );
  }

  Future<void> _runQueueReplacement({
    required List<String> songIds,
    required int startIndex,
    required bool autoPlay,
    required String context,
    required FutureOr<(List<SongsTableData>, int)> Function() resolve,
    required Future<void> Function({
      required int startIndex,
      required bool autoPlay,
    })
    recover,
    bool clearEmptyRows = false,
  }) {
    final normalizedStartIndex = songIds.isEmpty
        ? 0
        : startIndex.clamp(0, songIds.length - 1);
    if (songIds.isNotEmpty) _navigationIntent.select(normalizedStartIndex);
    final loadingSongId = songIds.isEmpty
        ? null
        : songIds[normalizedStartIndex];
    // A queue that is loaded again keeps its modes.
    final isNewQueue = _incoming?.modes != null;
    final generation = _supersedeQueueWork(
      isLoading: songIds.isNotEmpty,
      loadingSongId: loadingSongId,
      pendingLogicalQueueSongIds: songIds.length > 1 ? songIds : null,
      incoming: _incoming,
    );
    // Empty supplied input clears without row resolution or radio teardown.
    if (clearEmptyRows) {
      return _queueLane.run((token) async {
        await _ready;
        _checkQueueWorkCurrent(token, generation);
        await _clearQueueInternal(persist: true, generation: generation);
        _completeQueueLoad(generation);
      });
    }
    return _queueLane.run((token) async {
      int? nextRecoveryIndex;
      String? startSongId;
      var landed = false;
      try {
        await _ready;
        _checkQueueWorkCurrent(token, generation);
        _cancelCrossfade();
        _radioMetadataService.stop();
        _radioStation = null;
        // Unconditional: clearQueue() and _stopUnavailableRadio() null the
        // station themselves and a replace can cancel their lane job before
        // it re-applies the saved values.
        await _syncPlayerAdjustments();

        final (songs, selectedOccurrence) = await resolve();
        _checkQueueWorkCurrent(token, generation);
        final resolvedStartIndex = songs.isEmpty
            ? 0
            : selectedOccurrence.clamp(0, songs.length - 1);
        if (songs.isEmpty) {
          // Songs were asked for and none is known: keep the old queue.
          // With nothing listed (a station) the player is still stopped, and
          // the saved queue kept.
          if (songIds.isNotEmpty && _hasQueue) {
            _abandonQueueReplacement(generation);
            return;
          }
          _clearPendingLogicalQueue();
          await _clearQueueInternal(
            persist: songIds.isEmpty,
            generation: generation,
          );
          _completeQueueLoad(generation);
          return;
        }
        final nextOccurrence = _nextPlayableIndexAfterFailure(
          resolvedStartIndex,
          songs.length,
        );
        if (nextOccurrence != null) {
          // Map the next resolved occurrence back to the adapter's input position.
          final available = songs.map((song) => song.id).toSet();
          nextRecoveryIndex = songIds.indexed
              .where((entry) => available.contains(entry.$2.trim()))
              .elementAt(nextOccurrence)
              .$1;
        }
        _navigationIntent.select(resolvedStartIndex);
        _pendingLogicalQueueSongIds = songs.length > 1
            ? songs.map((song) => song.id).toList(growable: false)
            : null;
        _pendingLogicalQueueSongs = songs;

        _phase1BeganSongId = startSongId = songs[resolvedStartIndex].id;
        final startItem = await _replaceQueuePhase1(
          songs: songs,
          startIndex: resolvedStartIndex,
          autoPlay: autoPlay,
          persist: false,
          generation: generation,
          token: token,
        );
        if (startItem != null) {
          // Landed: a later failure must leave this song playing.
          if (_isActiveLoadGeneration(generation)) _wantedBeforeLoad = null;
          _phase1StartedSongId = startItem.song.id;
          landed = true;
          // A fill that fails stays on the song that landed.
          nextRecoveryIndex = null;
          await _saveListedQueue();
        }
        if (startItem == null || songs.length <= 1) {
          _completeQueueLoad(generation);
          return;
        }
        await _replaceQueuePhase2(
          songs: songs,
          startIndex: resolvedStartIndex,
          startItem: startItem,
          persist: true,
          token: token,
          generation: generation,
          deferTail: _shouldDeferTail(songs.length),
          keepUnavailable: !isNewQueue,
        );
        _completeQueueLoad(generation);
      } on OperationCancelledException {
        _queueDropReason = 'cancelled';
        AppLogger.debug('$context cancelled — superseded by newer command.');
      } on PlaybackLoadTimeoutException catch (error) {
        _queueDropReason = 'timeout:${error.operation}';
        if (!_isActiveLoadGeneration(generation)) return;
        // The count may have grown since the start was resolved.
        final capped = _autoFailovers >= _maxAutoFailovers;
        final nextIndex = capped ? null : nextRecoveryIndex;
        if (_player.audioSources.isEmpty && nextIndex != null) {
          _clearQueueReplacementMetadataAnchor();
          _setCurrentMediaItem(null);
          queue.add(const <MediaItem>[]);
        } else if (_player.audioSources.isEmpty && _hasQueue) {
          // Keep the listed queue reloadable by an explicit Play.
          _clearQueueReplacementMetadataAnchor();
          _loadedSourceFailed = true;
        }
        if (nextIndex != null) {
          // Admission of the recovery owns the next loading target; do not
          // publish a settled song backed by the empty retired player first.
          _countAutoFailover();
          unawaited(
            recover(
              startIndex: nextIndex,
              autoPlay: _latestExplicitTransportPlaying ?? autoPlay,
            ),
          );
        } else {
          // With an empty player the song that landed stays current, not the
          // one of the fill batch that hung.
          final failedId = landed && _player.audioSources.isEmpty
              ? startSongId
              : error.songId ?? loadingSongId;
          if (!_restoreReplacedQueue(generation, loadingSongId: failedId)) {
            _completeQueueLoad(
              generation,
              loadingSongId: failedId,
              failed: true,
            );
          }
        }
      } on Object catch (error) {
        // Desktop: only this file is bad, and the queue is listed: pass over it.
        final passOver =
            error is UnopenedFileException &&
            songIds.length > 1 &&
            _hasQueue &&
            _isActiveLoadGeneration(generation);
        // A queue that never started must not leave its own "play" for a
        // later failed tap or recovery to start the old song with.
        if (!passOver &&
            _isActiveLoadGeneration(generation) &&
            !_player.playing) {
          _dropFailedLoadPlay();
        }
        if (_restoreReplacedQueue(generation, loadingSongId: loadingSongId)) {
          rethrow;
        }
        // A listed queue stays, for an explicit Play.
        final reloadable = _player.audioSources.isEmpty && _hasQueue;
        final idleOnBadFile =
            passOver && _player.processingState == ProcessingState.idle;
        if ((reloadable || idleOnBadFile) &&
            _isActiveLoadGeneration(generation)) {
          _loadedSourceFailed = true;
        }
        _completeQueueLoad(
          generation,
          loadingSongId: loadingSongId,
          failed: reloadable || passOver,
        );
        if (passOver) {
          unawaited(
            _recoverCurrentSongFromRemotePlaybackFailure(
              reason: 'file did not open',
            ),
          );
        } else if (_isActiveLoadGeneration(generation) &&
            // Phase 1 may have paused the queue that stays.
            _requestedPlaying &&
            _hasQueue &&
            !_player.playing &&
            _sequenceMatchesQueue(_player)) {
          unawaited(_playWithFocusRecovery());
        }
        rethrow;
      }
    });
  }

  /// How to list the queue the player holds again, should the queue of one
  /// song that is about to take its place never start. While one such song
  /// never landed, the next keeps what is noted. A queue of several [songs]
  /// stays listed when its start fails.
  ({
    String by,
    void Function() relist,
    void Function() resumeListen,
    Map<String, bool> likes,
  })?
  _replacementNote(List<SongsTableData> songs) {
    if (songs.length != 1) return null;
    final by = songs.single.id;
    final earlier = _replacedQueue;
    if (earlier != null && _unlandedRow != null && _listsOnly(earlier.by)) {
      return (
        by: by,
        relist: earlier.relist,
        resumeListen: earlier.resumeListen,
        likes: earlier.likes,
      );
    }
    // Not a new queue: this one is loaded again.
    if (_incoming?.modes == null || !_hasQueue) return null;
    final lists = _currentQueueRestorePoint();
    final place = _listedPlace;
    final row = math.max(0, (place.row ?? 0) - lists.head.length);
    final modes = (
      shuffled: _shuffleEnabled,
      originalOrder: _originalOrder,
      repeat: _desiredLoopMode,
    );
    return (
      by: by,
      resumeListen: _keptListen(),
      likes: <String, bool>{},
      relist: () {
        // A Repeat pressed since the new song was listed stays.
        final pressed = _desiredLoopMode != _newQueueLoopMode;
        _setQueueModes((
          shuffled: modes.shuffled,
          originalOrder: modes.originalOrder,
          repeat: pressed ? _desiredLoopMode : modes.repeat,
        ));
        _listQueue(
          takesIncoming: false,
          items: lists.items,
          head: lists.head,
          tail: lists.tail,
          start: row,
          restoredAt: place.position,
        );
        // As after a cold start, also at 0:00.
        _unlandedRow = null;
        _restoredQueueIndex = row;
      },
    );
  }

  /// Lists the replaced queue again, unloaded at its place and not playing,
  /// when the start of the song that replaced it failed (#1708), and ends the
  /// load. Not once the user has moved on: Stop, Clear and a station dropped the
  /// note, the listed queue is another, or an edit waits on this load (its rows
  /// were asked on the new song, which therefore stays). False when nothing came
  /// back.
  ///
  /// All in one step, so that every later command finds the old queue. The
  /// player is emptied behind it in the lane, where whatever loads next waits.
  bool _restoreReplacedQueue(int generation, {String? loadingSongId}) {
    // An overtaken load leaves the note to the one that overtook it.
    if (!_isActiveLoadGeneration(generation)) return false;
    final replaced = _replacedQueue;
    _replacedQueue = null;
    if (replaced == null ||
        _openQueueEdits > 0 ||
        _unlandedRow == null ||
        !_listsOnly(replaced.by)) {
      return false;
    }
    // Also the Play pressed while the new song loaded: it was not for this one.
    _supersedeTransportIntent(shouldPlay: false);
    replaced.relist();
    // Likes given since the old queue was noted.
    for (final MapEntry(:key, :value) in replaced.likes.entries) {
      unawaited(_syncSongLikedState(key, liked: value));
    }
    // Next and Previous go from the row that came back.
    _navigationIntent.reset();
    replaced.resumeListen();
    // No failure is this queue's: Play loads it instead of recovering it, and a
    // seek is taken.
    _loadedSourceFailed = false;
    _queueRestoreOutcome = 'restored';
    _completeQueueLoad(generation, loadingSongId: loadingSongId, failed: true);
    // Songs may have been renamed since they were noted.
    if (_songIdentityAliases.isNotEmpty) _remapQueueToCanonicalIds();
    unawaited(_saveListedQueue());
    unawaited(_emptyUnheldPlayer());
    return true;
  }

  /// Whether [songId] alone is listed, also under the id it has by now.
  bool _listsOnly(String songId) =>
      _listedQueueIds.length == 1 &&
      _canonicalSongId(_listedQueueIds.single) == _canonicalSongId(songId);

  /// Empties a player that does not hold the listed queue, in the lane. What
  /// ran there before may have loaded the queue: then it stays. A newer command
  /// that drops this may fail as well, so it is asked again behind that one.
  Future<void> _emptyUnheldPlayer() async {
    var ran = false;
    await _queueLane.enqueue((_) {
      ran = true;
      return _emptyUnheldPlayerLocked();
    });
    if (!ran && !_disposeHandlerStarted) await _emptyUnheldPlayer();
  }

  Future<void> _emptyUnheldPlayerLocked() async {
    // Closing: nothing is published or touched any more.
    if (_disposeHandlerStarted) return;
    // Once started, both steps run: a newer command waits for them.
    Future<void> step(String operation, Future<void> Function() action) =>
        _runTimedPlayerOperation(
          generation: _activeLoadGeneration,
          operation: operation,
          action: action,
          timeout: _playerResetTimeout,
          cancelAfterSuccess: false,
        );
    try {
      if (_queueUnheld &&
          (_player.audioSources.isNotEmpty || _player.playing)) {
        await step('restore queue stop', _player.stop);
        await step(
          'restore queue sources reset',
          () => _player.setAudioSources(const <AudioSource>[]),
        );
      }
    } on Object catch (error) {
      // A hung player was replaced by an empty one.
      AppLogger.debug('Unloading a failed song ended early: $error');
    }
    // The player's own reports were not the listed queue's until now.
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  /// The repeat mode "When the queue ends" gives a new queue.
  LoopMode get _newQueueLoopMode =>
      _readRuntimeSettings().queueEndStartAgain ? LoopMode.all : LoopMode.off;

  Future<void> _replaceQueueFromIds(
    List<String> songIds, {
    required int startIndex,
    required bool autoPlay,
    required bool persist,
    bool expandMatchFlows = true,
    int? asked,
  }) async {
    final generation = _activeLoadGeneration;
    final expansion = await _expandMatchFlowIds(
      songIds.map(_canonicalSongId).toList(growable: false),
      startIndex: startIndex,
      expandMatchFlows: expandMatchFlows,
    );
    startIndex = expansion.startIndex;
    final all = await _libraryDao.getSongsByIds(expansion.songIds);
    final gone = {
      ...await _goneSongIds(all, repair: true),
      ...await _unreachableSongIds(all),
    };
    final (songs, start) = _withoutSongs(all, gone, startIndex);
    // Overtaken while the rows and downloads were read: what is coming now is
    // not this.
    if (!_isActiveLoadGeneration(generation)) {
      throw OperationCancelledException();
    }
    // None is known: what is listed, or playing, stays.
    if (songs.isEmpty) return;
    _incoming = _IncomingQueue(over: _listedPlace, modes: _newQueueModes(null));
    await _setQueueFromSongs(
      songs,
      startIndex: start,
      autoPlay: autoPlay,
      persist: persist,
      asked: asked,
    );
  }

  /// Another server's songs without a download. No source can be built for
  /// them here, and one such row would fail the whole load. They are not lost:
  /// only this load leaves them out. None when the lookup fails, as for
  /// [_goneSongIds].
  Future<Set<String>> _unreachableSongIds(List<SongsTableData> songs) async {
    final api = _readApiClient();
    if (api == null) return const {};
    final foreign = {
      for (final song in songs)
        if (!song.id.startsWith('local:') &&
            sourceOf(song.id, api: api) == null)
          song.id,
    };
    if (foreign.isEmpty) return const {};
    try {
      return foreign.difference(
        await _rollingCacheManager.getPermanentlyCachedSongIds(),
      );
    } on Object catch (error) {
      if (_standsDownFor('other server song check', error)) rethrow;
      AppLogger.warning('Could not check for songs of another server: $error');
      return const {};
    }
  }

  /// [songs] without the [gone] ones ([_goneSongIds]), and [startIndex] in them:
  /// the same song, or the next one left. All of them when nothing is left, so
  /// the load reports it.
  (List<SongsTableData>, int) _withoutSongs(
    List<SongsTableData> songs,
    Set<String> gone,
    int startIndex,
  ) {
    bool isLeft(SongsTableData song) => !gone.contains(song.id);
    if (gone.isEmpty || !songs.any(isLeft)) return (songs, startIndex);
    final left = songs.where(isLeft).toList(growable: false);
    final start = songs.take(startIndex).where(isLeft).length;
    return (left, math.min(start, left.length - 1));
  }

  Future<MatchFlowExpansionResult> _expandMatchFlowIds(
    List<String> songIds, {
    required int startIndex,
    required bool expandMatchFlows,
  }) {
    return _matchFlowDao.expandQueueSongIds(
      songIds,
      startIndex: startIndex,
      enabled: expandMatchFlows && _readRuntimeSettings().matchFlowEnabled,
    );
  }

  Future<void> _clearQueueInternal({
    required bool persist,
    int generation = 0,
  }) async {
    void checkCurrent() {
      if (generation > 0 && !_isActiveLoadGeneration(generation)) {
        throw OperationCancelledException();
      }
    }

    checkCurrent();
    _replacedQueue = null;
    _unlandedRow = null;
    _restoredQueueIndex = null;
    _clearQueueReplacementMetadataAnchor();
    _queueItems.clear();
    // Shuffle belongs to a queue: the next one takes its mode from the action
    // that starts it.
    _shuffleEnabled = false;
    _originalOrder = null;
    await _clearDeferredTail();
    checkCurrent();
    if (generation > 0) {
      await _runTimedPlayerOperation(
        generation: generation,
        operation: 'clear queue stop',
        action: _player.stop,
        timeout: _playerResetTimeout,
      );
      await _runTimedPlayerOperation(
        generation: generation,
        operation: 'clear queue sources reset',
        action: () => _player.setAudioSources(const <AudioSource>[]),
        timeout: _playerResetTimeout,
      );
    } else {
      await _player.stop();
      await _player.setAudioSources(const <AudioSource>[]);
    }
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck != null) {
      if (generation > 0) {
        await _runTimedPlayerOperation(
          generation: generation,
          operation: 'clear queue inactive stop',
          action: inactiveDeck.stop,
          timeout: _playerResetTimeout,
        );
        await _runTimedPlayerOperation(
          generation: generation,
          operation: 'clear queue inactive reset',
          action: () => inactiveDeck.setAudioSources(const <AudioSource>[]),
          timeout: _playerResetTimeout,
        );
      } else {
        await inactiveDeck.stop();
        await inactiveDeck.setAudioSources(const <AudioSource>[]);
      }
      await _applyAdjustmentsToPlayer(inactiveDeck, _appliedAdjustments);
      checkCurrent();
      await _setVolumeIfChanged(inactiveDeck, 0);
      checkCurrent();
    }
    await _applyAdjustmentsToPlayer(_player, _appliedAdjustments);
    checkCurrent();
    _updateScrobbleSession(null);
    queue.add(const <MediaItem>[]);
    _setCurrentMediaItem(null);
    if (persist) {
      // A running save would bring the cleared songs back.
      await _persistTail;
      await _playQueueDao.clearQueue();
      _savedQueueIds = null;
      checkCurrent();
    }
    _clearOwed = false;
    _broadcastPlaybackState();
    _emitSnapshot();
  }
}
