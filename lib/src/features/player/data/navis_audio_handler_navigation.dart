part of 'navis_audio_handler.dart';

extension _NavisNavigation on NavisAudioHandler {
  int _supersedeTransportIntent({bool? shouldPlay, bool preserveSeek = false}) {
    if (!preserveSeek || shouldPlay != null) cancelSeekPreview();
    if (!preserveSeek || (shouldPlay != null && _pendingSeek == null)) {
      _seekFailureBlocksRecovery = false;
    }
    if (!preserveSeek) {
      _invalidateTranscodeEndOccurrence();
      _prematureTranscodeDeparture = null;
      // Navigation, stop, queue loads and radio all move the position.
      _anomalies.expect('transport');
      _seekLane.cancelCurrent();
      _cancelPendingSeek();
    }
    _resumeLockCacheDownloads();
    _focusRetryTimer?.cancel();
    _focusDeniedGeneration = null;
    _focusRetries = 0;
    _focusDeniedSince = null;
    _networkRetryTimer?.cancel();
    _networkRetries = 0;
    _pendingRemoteRecovery = null;
    _remoteRecoveryWasOffline = false;
    _pendingRadioRecovery = null;
    _radioRecovered = null;
    _remotePlaybackRecoveryAttempts.clear();
    _firstByteAllowanceUsed.clear();
    if (shouldPlay != null) {
      _latestExplicitTransportPlaying = shouldPlay;
      _wantedBeforeLoad = null;
    }
    return ++_transportGeneration;
  }

  /// Takes over the intent for a command that loads another song. Its own
  /// [shouldPlay] counts as wanted only once the song landed: a failed load
  /// keeps "play" only if it was wanted before this one and every unfinished
  /// load it superseded. A player that is playing has landed.
  int _admitLoadIntent({required bool shouldPlay}) {
    final wasWanted =
        _requestedPlaying && (_player.playing || (_wantedBeforeLoad ?? true));
    final generation = _supersedeTransportIntent(shouldPlay: shouldPlay);
    _wantedBeforeLoad = wasWanted;
    return generation;
  }

  /// Ends the "play" of a load that failed: it was not wanted before. The
  /// caller checks that the load is still the current one.
  void _dropFailedLoadPlay() {
    if (_wantedBeforeLoad == false) _latestExplicitTransportPlaying = false;
  }

  bool _isCurrentTransportIntent(int generation) =>
      generation == _transportGeneration;

  Future<void> _navigateRelative({required bool forward}) {
    cancelSeekPreview();
    _resetFailoverAccounting();
    final logicalIds = _logicalQueueIds;
    final confirmedIndex = _logicalIndexOf(
      _resolveCurrentQueueMetadata().currentIndex ?? _player.currentIndex,
    );
    final effectiveOrder =
        _pendingLogicalQueueSongIds == null &&
            _player.effectiveIndices.length == logicalIds.length
        ? _player.effectiveIndices
        : List<int>.generate(logicalIds.length, (index) => index);
    final decision = _navigationIntent.relative(
      forward: forward,
      confirmedIndex: confirmedIndex,
      confirmedPosition: _restoredRow != null
          ? _restoredQueuePosition
          : _transportPosition,
      effectiveOrder: effectiveOrder,
      // The user's mode: the native loop is off while songs are deferred.
      loopAll: _shownRepeat == LoopMode.all,
    );
    final cue = switch (decision.outcome) {
      PlaybackNavigationOutcome.next => TransportVisualIntent.next,
      PlaybackNavigationOutcome.previous => TransportVisualIntent.previous,
      PlaybackNavigationOutcome.restart => TransportVisualIntent.restartCurrent,
      PlaybackNavigationOutcome.unavailableNext =>
        TransportVisualIntent.unavailableNext,
      PlaybackNavigationOutcome.unavailablePrevious =>
        TransportVisualIntent.unavailablePrevious,
    };
    _emitTransportVisualCue(cue, fromSongId: _snapshot.currentSongId);
    if (!decision.canApply) {
      final index = decision.index;
      if (decision.outcome == PlaybackNavigationOutcome.unavailableNext &&
          index != null &&
          index == logicalIds.length - 1) {
        // Pass the desired occurrence, which may still be loading in a burst.
        _onPersonalRadioQueueEnd?.call((
          index: index,
          songId: logicalIds[index],
        ));
      }
      return Future<void>.value();
    }
    // A newer Next, Previous or restart replaces any Next held at the tail.
    _onPersonalRadioQueueEnd?.call(null);
    _invalidatePendingStartupSelection();
    if (forward && decision.index == 0 && _shouldStartNextShufflePass) {
      return _startNextShufflePass(
        shouldPlay: _latestExplicitTransportPlaying ?? _player.playing,
        isNext: true,
      );
    }
    return _applyNavigationDecision(
      decision,
      logicalIds: logicalIds,
      shouldPlay: _latestExplicitTransportPlaying ?? _player.playing,
      context: forward ? 'skip next' : 'skip previous',
      passOver: switch (decision.outcome) {
        PlaybackNavigationOutcome.next => 1,
        PlaybackNavigationOutcome.previous => -1,
        _ => 0,
      },
    );
  }

  /// [passOver] is the way (1 onward, -1 back) to go on in when the target is
  /// not in the player and cannot play now; with 0 such a target fails the
  /// navigation and the playing song goes on. [natural]: no song was asked
  /// for, so when none is left the queue has simply ended. [wrap] goes on from
  /// the other end too, also without Repeat All.
  Future<void> _applyNavigationDecision(
    PlaybackNavigationDecision decision, {
    required List<String> logicalIds,
    required bool shouldPlay,
    required String context,
    int passOver = 0,
    bool natural = false,
    bool wrap = false,
  }) {
    // Landing on the song that plays as an offset stream would restart it at
    // its offset, the middle of the song: reload it from the start instead.
    if (decision.index == _logicalCurrentIndex &&
        _positionOffsetOf(_currentMediaItem) > Duration.zero) {
      _navigationIntent.confirm(decision.revision);
      _supersedeTransportIntent(shouldPlay: shouldPlay);
      return seek(Duration.zero);
    }
    final restorePosition =
        decision.outcome != PlaybackNavigationOutcome.restart &&
            _logicalIndexOf(_restoredRow) == decision.index
        ? _restoredQueuePosition
        : Duration.zero;
    var requestedIndex = decision.index!;
    var targetId = logicalIds[requestedIndex];
    _transportTrace.record(
      'navigate',
      () => <String, Object?>{
        'context': context,
        'outcome': decision.outcome.name,
        'requestedIndex': requestedIndex,
        'fromIndex': _player.currentIndex,
        'targetSongId': targetId,
        'positionMs': _player.position.inMilliseconds,
      },
    );
    // Every navigation is a song start, even to another copy of the song
    // that plays now: Smart ReplayGain looks at the neighbours again.
    _smartNeighbours.clear();
    if (_navigationInFlightRevision != null) {
      _navigationSupersededCount++;
    }
    _navigationInFlightRevision = decision.revision;
    _navigationIssuedAt = DateTime.now();
    _queueFinished = false;
    final transportGeneration = _admitLoadIntent(shouldPlay: shouldPlay);
    final interruptsFill = _queueFilling;
    final generation = _supersedeQueueWork(
      isLoading: true,
      loadingSongId: targetId,
      pendingLogicalQueueSongIds: _pendingLogicalQueueSongIds,
      navigation: true,
    );
    // The lane may be busy for a while and the title already shows the
    // target: a cold remote target silences the old song from this moment.
    if (_pendingLogicalQueueSongIds == null) {
      final index = _locateQueueTarget(targetId, requestedIndex);
      // The target's index is logical; the player's rows start after the
      // deferred head.
      final row = index - _deferredHead.length;
      if (row >= 0 && _coldRemoteUriAt(row, targetId) != null) {
        _armWarmMute(_queueItems.elementAtOrNull(row));
      }
    }
    final pendingSongs = _pendingLogicalQueueSongIds == null
        ? null
        : _pendingLogicalQueueSongs;
    final issuedAt = _navigationIssuedAt!;
    final work = _queueLane.navigate((token) async {
      // The gap from `navigate` is the wait for the lane; the gap to the end
      // of the remote warm-up is the origin's.
      _transportTrace.record(
        'navigateLaneStart',
        () => <String, Object?>{
          'targetSongId': targetId,
          'requestedIndex': requestedIndex,
          'waitedMs': DateTime.now().difference(issuedAt).inMilliseconds,
        },
      );
      var index = requestedIndex;
      var selectionConfirmed = false;
      var rebuiltPendingQueue = false;
      int? preparedTargetIndex;
      // Set for a far jump, so a target that cannot load leaves the old
      // queue playing.
      _QueueRestorePoint? farJumpRestore;
      final clears = _queueClears;
      var nothingPlayable = false;
      // The player failed the song while the seek waited for it, or a file
      // failed its reload.
      var seekFailed = false;
      // Once the rebuild's song landed it stays: a later failure in the fill
      // does not bring the old queue back.
      var rebuildLanded = false;
      void confirmSelection() {
        if (selectionConfirmed || !_isActiveLoadGeneration(generation)) return;
        selectionConfirmed = true;
        // The landed song is what a later failed tap must leave playing.
        _wantedBeforeLoad = null;
        _navigationIntent.confirm(decision.revision);
        _navigationCompletedCount++;
        _scheduleTransportPersistence(context: context);
        _emitSnapshot();
      }

      Future<void> failNavigation(Object error, StackTrace stackTrace) async {
        if (natural && nothingPlayable) {
          // The queue ends here for now; a release goes on once one can play.
          _wantedBeforeLoad = null;
          if (farJumpRestore case final restore?
              when _queueUnheld || !_sequenceMatchesQueue(_player)) {
            // A song that did not load emptied the player: stay on the last,
            // for a Play pressed since then to start.
            final pressed =
                !_isCurrentTransportIntent(transportGeneration) &&
                _latestExplicitTransportPlaying == true;
            if (!pressed) {
              _latestExplicitTransportPlaying = false;
              if (_player.playing) await _player.pause();
            }
            await _restoreQueueAfterFailedJump(restore, token);
            if (!_isActiveLoadGeneration(generation)) return;
            if (pressed && !_queueUnheld) {
              _navigationIntent.confirm(decision.revision);
              _completeQueueLoad(generation);
              return;
            }
            if (_queueUnheld) {
              _latestExplicitTransportPlaying = false;
              if (_player.playing) await _player.pause();
              if (!_isActiveLoadGeneration(generation)) return;
            }
          }
          _navigationIntent.confirm(decision.revision);
          _backOffTailRelease();
          _queueFinished = true;
          _completeQueueLoad(generation);
          return;
        }
        // The navigation's own "play" ends with it, before anything reads it:
        // a restore or a later failed tap would start a paused player.
        // The live field, not the transport generation: a seek bumps that
        // without saying play or pause, while Play and Pause set the field.
        // Only for the latest navigation: the field is the newest one's.
        if (_navigationIntent.isCurrent(decision.revision)) {
          _dropFailedLoadPlay();
          if (wrap && nothingPlayable) {
            // No song of the queue can play: that ends the Play itself.
            _latestExplicitTransportPlaying = false;
            if (_player.playing) await _player.pause();
            if (!_isActiveLoadGeneration(generation)) return;
          }
        }
        final unopened = _unopenedSongId == targetId;
        // A rebuild lists the whole queue before it loads: an unopened file
        // keeps that queue, to pass over the song.
        final restore = rebuildLanded || (rebuiltPendingQueue && unopened)
            ? null
            : farJumpRestore;
        if (restore != null) await _restoreQueueAfterFailedJump(restore, token);
        _navigationIntent.confirm(decision.revision);
        _completeQueueLoad(generation, loadingSongId: targetId, failed: true);
        if (unopened) {
          return _recoverCurrentSongFromRemotePlaybackFailure(
            reason: 'file did not open',
          );
        }
        // A song the player failed. A stream gets the recovery of one that
        // fails while playing: retry, wait for the network, skip. A file has
        // none: it is shown stopped, for Play or a tap to load it again.
        // Not a restored queue: its song is not the one that failed.
        final failedSong = restore == null && seekFailed;
        if (failedSong && _isRemoteStreamKind(_currentSourceKind)) {
          // Not awaited: its reload needs the lane this navigation holds.
          unawaited(
            _recoverCurrentSongFromRemotePlaybackFailure(
              reason: 'navigation target failed',
              error: error,
              stackTrace: stackTrace,
            ),
          );
          return;
        }
        if (failedSong) {
          _latestExplicitTransportPlaying = false;
          if (_player.playing) await _player.pause();
          if (!_isActiveLoadGeneration(generation)) return;
        }
        // A reload this navigation superseded left playback to it.
        if (_requestedPlaying &&
            _hasQueue &&
            _isCurrentTransportIntent(transportGeneration) &&
            !_player.playing &&
            _sequenceMatchesQueue(_player)) {
          unawaited(_playWithFocusRecovery());
        }
        _emitLoadFailure(
          operation: context,
          message: 'Could not change to the selected track.',
          songId: targetId,
        );
        AppLogger.warning('Manual navigation failed: $error\n$stackTrace');
      }

      try {
        await _ready;
        _checkQueueWorkCurrent(token, generation);
        _cancelCrossfade();

        List<SongsTableData>? rebuildSongs;
        if (_pendingLogicalQueueSongIds != null) {
          rebuildSongs =
              pendingSongs ?? await _libraryDao.getSongsByIds(logicalIds);
          _checkQueueWorkCurrent(token, generation);
          if (rebuildSongs.length != logicalIds.length) {
            throw StateError('A queued song is no longer available.');
          }
        } else {
          // Queue edits that ran after this decision may have moved the song.
          index = _locateQueueTarget(targetId, requestedIndex);
          if (index < 0) {
            throw StateError('The selected song is no longer queued.');
          }
          // A player that no longer holds the queue (rebuilt empty after a
          // timeout) is rebuilt around the target, as for a far jump.
          // A stopped load may still have filled it: the queue's own start row
          // counts until a load lands it.
          final playerHoldsQueue =
              !_queueUnheld && _sequenceMatchesQueue(_player);
          if (playerHoldsQueue &&
              !interruptsFill &&
              index < _deferredHead.length &&
              _deferredHead.length - index <= _queueWindow.nearJump) {
            // A played song released from the player: bring it back with
            // the songs after it and a page before it (so further Previous
            // presses stay in the player), then seek.
            try {
              await _releaseHead(
                count: _deferredHead.length - index + _queueWindow.page,
              );
            } on PlaybackSourceTemporarilyUnavailableException {
              // Behind songs that cannot play now: rebuilt around it below.
            }
            _checkQueueWorkCurrent(token, generation);
            index = _locateQueueTarget(targetId, index);
            if (index < 0) {
              throw StateError('The selected song is no longer available.');
            }
          }
          var materialised = index - _deferredHead.length;
          final offset = materialised - _queueItems.length;
          if (playerHoldsQueue &&
              // Of a queue still filling, load the song alone first.
              !interruptsFill &&
              offset >= 0 &&
              offset < _queueWindow.nearJump) {
            // Near the materialised end: release through the target and
            // seek, as for any queued song.
            final before = _queueItems.length;
            var released = const <int?>[];
            try {
              released = await _releaseTail(
                count: offset + 1 + _queueWindow.ahead,
              );
            } on PlaybackSourceTemporarilyUnavailableException {
              // Behind songs that cannot play now: rebuilt around it below.
            }
            _checkQueueWorkCurrent(token, generation);
            final landed = released.skip(offset).nonNulls.firstOrNull;
            if (landed != null) {
              materialised = before + landed;
            } else if (released.length > offset) {
              throw StateError('The selected song is no longer available.');
            } else {
              // The songs released before it may have lost some.
              index = _locateQueueTarget(targetId, index);
            }
          }
          if (playerHoldsQueue &&
              materialised >= 0 &&
              materialised < _queueItems.length) {
            index = materialised;
          } else {
            // Far into the tail or the played head: rebuild the player
            // around the target. Only a window around it is materialised;
            // the old queue is kept if the target cannot load.
            final logicalTarget = index;
            final entries = _logicalQueueEntries();
            final rows = await _rowsForDeferredEntries(entries);
            _checkQueueWorkCurrent(token, generation);
            final songs = <SongsTableData>[];
            final missing = <String>[];
            var jumpIndex = -1;
            for (var i = 0; i < rows.length; i++) {
              final row = rows[i];
              if (row == null) {
                missing.add(entries[i].id);
                continue;
              }
              if (i == logicalTarget) jumpIndex = songs.length;
              songs.add(row);
            }
            if (jumpIndex < 0) {
              throw StateError('The selected song is no longer available.');
            }
            farJumpRestore = _currentQueueRestorePoint(missing: missing);
            rebuildSongs = songs;
            index = jumpIndex;
            _setQueueReplacementMetadataAnchor(
              expectedIndex: index,
              mediaItem: _mediaItemForSong(songs[index]),
            );
            _setCurrentMediaItem(_queueReplacementMetadataAnchor!.mediaItem);
            _pendingLogicalQueueSongIds = List<String>.unmodifiable(
              songs.map((song) => song.id),
            );
            _pendingLogicalQueueSongs = songs;
            _emitSnapshot();
          }
        }

        if (rebuildSongs != null) {
          rebuiltPendingQueue = true;
          // A new queue has nothing to go back to once it is listed.
          if (_hasQueue && _incoming == null) {
            farJumpRestore ??= _currentQueueRestorePoint();
          }
          final songs = rebuildSongs;
          final rebuildIds = songs
              .map((song) => song.id)
              .toList(growable: false);
          final wraps = wrap || _desiredLoopMode == LoopMode.all;
          final onward = <int>[
            if (passOver != 0)
              for (var i = 1; i < songs.length; i++)
                if (index + i * passOver case final row
                    when wraps || row >= 0 && row < songs.length)
                  row % songs.length,
          ];
          _PreparedQueueItem? startItem;
          var position = restorePosition;
          while (true) {
            try {
              startItem = await _replaceQueuePhase1(
                songs: songs,
                startIndex: index,
                initialPosition: position,
                autoPlay: false,
                persist: false,
                generation: generation,
                token: token,
              );
              break;
            } on Object catch (error) {
              if (error is! PlaybackSourceUnavailableException) {
                // Nobody asked for this song: like any that fails on its own,
                // it is passed over, up to the failover cap.
                if (!natural ||
                    error is OperationCancelledException ||
                    error is PlaybackLoadTimeoutException) {
                  rethrow;
                }
                if (_autoFailovers >= _maxAutoFailovers) {
                  nothingPlayable = true;
                  rethrow;
                }
                _countAutoFailover();
              }
              final next = await _firstPlayable(
                songs,
                onward.skip(onward.indexOf(index) + 1),
                () => _checkQueueWorkCurrent(token, generation),
              );
              if (next == null) {
                nothingPlayable = true;
                rethrow;
              }
              index = next;
              position = Duration.zero;
              _loadingSongId = targetId = rebuildIds[index];
              requestedIndex = logicalIds.elementAtOrNull(index) == targetId
                  ? index
                  : math.max(0, logicalIds.indexOf(targetId));
            }
          }
          rebuildLanded = startItem != null;
          _checkQueueWorkCurrent(token, generation);
          if (shouldPlay && _isCurrentTransportIntent(transportGeneration)) {
            unawaited(_playWithFocusRecovery());
          }
          final preparedMetadata = _resolveCurrentQueueMetadata();
          if (_logicalIndexOf(preparedMetadata.currentIndex) == index &&
              preparedMetadata.mediaItem?.id == rebuildIds[index]) {
            confirmSelection();
          }
          await _saveListedQueue();
          if (startItem != null) preparedTargetIndex = 0;
          if (startItem != null && songs.length > 1) {
            preparedTargetIndex = await _replaceQueuePhase2(
              songs: songs,
              startIndex: index,
              startItem: startItem,
              persist: true,
              token: token,
              generation: generation,
              deferTail: _shouldDeferTail(songs.length),
            );
          }
        } else {
          final uri = _coldRemoteUriAt(index, targetId);
          var coldRemote = uri != null;
          if (coldRemote) {
            // The old song keeps its deck until the origin answers: silent.
            final target = _queueItems.elementAtOrNull(index);
            _armWarmMute(target);
            final outcome = await _warmRemoteStream(
              uri,
              songId: targetId,
              trigger: 'navigate',
              lockCacheSource: _lockCacheSourceOf(
                _player.audioSources.elementAtOrNull(index),
              ),
              stillWanted: () =>
                  !token.isCancelled && _isActiveLoadGeneration(generation),
              sidecarItem: target,
              // Desktop: the finished sidecar file replaces the target's
              // stream here, holding the lane (a queued repair would run
              // behind this navigation).
              sidecarSwap: () async {
                final playing = _player.currentIndex;
                _sidecarSwapPlayingId = playing == null
                    ? null
                    : _queueItems.elementAtOrNull(playing)?.id;
                try {
                  // The captured [target] may have been replaced by a copyWith
                  // during the wait (cover cached, like): swap the live one.
                  final head = _deferredHead.length;
                  final at = _locateQueueTarget(targetId, index + head) - head;
                  if (at < 0) return false;
                  final live = _queueItems.elementAtOrNull(at);
                  if (live == null || live.id != targetId) return false;
                  final swapped = await _repairOffsetEntry(live, token);
                  if (swapped) _afterQueueEdit(context: 'offset entry repair');
                  return swapped;
                } finally {
                  _sidecarSwapPlayingId = null;
                }
              },
            );
            _checkQueueWorkCurrent(token, generation);
            if (_isDesktopRuntime && outcome != 'skipped') {
              // The watchdog after a wait that timed out is the short one. A
              // seek or pause meanwhile moved the generation: use the live one.
              if (outcome == 'timeout') {
                _firstByteAllowanceUsed.add('$_transportGeneration:$targetId');
              }
              // The swap replaced the entry (or failed half-way): find it.
              final located = _locateQueueTarget(
                targetId,
                index + _deferredHead.length,
              );
              if (located < _deferredHead.length) {
                throw StateError('The selected song is no longer queued.');
              }
              index = located - _deferredHead.length;
              coldRemote = _coldRemoteUriAt(index, targetId) != null;
            }
          }
          // The target can sound as soon as the player moves to it.
          _lowerHeldGain(_queueItems.elementAtOrNull(index));
          try {
            if (_player.processingState != ProcessingState.loading) {
              await _runTimedPlayerOperation(
                generation: generation,
                operation: 'manual queue navigation',
                action: () async {
                  try {
                    await _seekPlayerToIndex(index, token: token);
                  } on PlayerException {
                    seekFailed = true;
                    rethrow;
                  }
                },
                songId: targetId,
                timeout: coldRemote
                    ? _timeouts.remoteLoad
                    : _playerControlTimeout,
              );
            }
            _checkQueueWorkCurrent(token, generation);
            // just_audio ignores seek while loading, and a player whose file
            // failed loads nothing for one. Reload the complete source list at
            // the desired index rather than accepting that no-op as success;
            // `audioSource` alone is only the first playlist child.
            if (_player.processingState == ProcessingState.loading ||
                _remoteSourceFailed &&
                    !_isRemoteStreamKind(_currentSourceKind) ||
                _player.currentIndex != index) {
              final sources = List<AudioSource>.of(_player.audioSources);
              if (sources.isEmpty || index >= sources.length) {
                throw StateError(
                  'Playback source is unavailable for navigation.',
                );
              }
              await _runTimedPlayerOperation(
                generation: generation,
                operation: 'manual navigation stop loading',
                action: _player.stop,
                songId: targetId,
                timeout: _playerResetTimeout,
              );
              _checkQueueWorkCurrent(token, generation);
              await _runTimedPlayerOperation(
                generation: generation,
                operation: 'manual navigation reload',
                extendWhileDownloading: true,
                timeout: coldRemote ? _timeouts.remoteLoad : _playerLoadTimeout,
                action: () async {
                  try {
                    await _player.setAudioSources(
                      sources,
                      preload: true,
                      initialIndex: index,
                      initialPosition: Duration.zero,
                    );
                  } on PlayerException {
                    // A file has no recovery to take this over.
                    if (!_isRemoteStreamKind(_currentSourceKind)) {
                      seekFailed = true;
                    }
                    rethrow;
                  }
                },
                songId: targetId,
              );
            }
            _checkQueueWorkCurrent(token, generation);
          } on OperationCancelledException {
            await _levelSupersededSource();
            rethrow;
          }
        }

        _checkQueueWorkCurrent(token, generation);
        if (farJumpRestore != null) {
          _reportDroppedSongs(farJumpRestore.missing, QueueDropReason.rebuild);
        }
        final confirmedMetadata = _resolveCurrentQueueMetadata();
        if (rebuiltPendingQueue
            ? preparedTargetIndex == null ||
                  confirmedMetadata.currentIndex != preparedTargetIndex ||
                  confirmedMetadata.mediaItem?.id !=
                      rebuildSongs?.elementAtOrNull(index)?.id
            : _player.currentIndex != index) {
          throw StateError('Player did not confirm the requested queue entry.');
        }
        // Also under a newer Next that starts the next shuffle pass: that waits
        // in the lane, and may find that this song is not the last one.
        if (shouldPlay &&
            _isCurrentTransportIntent(transportGeneration) &&
            !_player.playing) {
          unawaited(_playWithFocusRecovery());
        }
        confirmSelection();
        _completeQueueLoad(generation);
        // The song just left may be an offset stream: repair its entry as a
        // queued edit, ahead of any later navigation. The reopen below is the
        // safety net for a landing that beat the repair.
        _repairDepartedOffsetEntries();
        if (!rebuiltPendingQueue &&
            _positionOffsetOf(_queueItems.elementAtOrNull(index)) >
                Duration.zero) {
          unawaited(seek(Duration.zero));
        }
      } on OperationCancelledException catch (error, stackTrace) {
        // Usually a later command cancelled this work and owns the target.
        // When nothing did, the cancellation came from inside (a release that
        // lost a race with a queue change), and nothing else would finish
        // this load: it would stay loading and stop every refill.
        if (_disposeHandlerStarted ||
            token.isCancelled ||
            !_isActiveLoadGeneration(generation)) {
          return;
        }
        await failNavigation(error, stackTrace);
      } on PlaybackLoadTimeoutException {
        if (!_isActiveLoadGeneration(generation)) return;
        _navigationTimeoutCount++;
        _navigationIntent.confirm(decision.revision);
        // Edits wait behind a start of added songs, and the rebuild below would
        // drop them: let them run, then start the same row once more.
        if (decision.revision == _insertStartRevision && _openQueueEdits > 0) {
          _completeQueueLoad(generation);
          unawaited(_selectIndex(requestedIndex));
          _insertStartRevision = _navigationIntent.revision;
          return;
        }
        // Retry the requested occurrence first. Phase 1 warms remote streams
        // and its replacement lifecycle advances only if that load also fails.
        final resumePlaying = _latestExplicitTransportPlaying ?? shouldPlay;
        var recoveryRows = pendingSongs;
        var recoveryIndex = requestedIndex;
        if (recoveryRows == null && logicalIds.any(_remoteRows.containsKey)) {
          final rows = await _rowsForDeferredEntries(<_DeferredQueueEntry>[
            for (final id in logicalIds)
              _DeferredQueueEntry(id, _remoteRows[id]),
          ]);
          if (!_isActiveLoadGeneration(generation)) return;
          recoveryRows = rows.nonNulls.toList(growable: false);
          recoveryIndex = _startIndexAfterRowResolution(
            logicalIds,
            requestedIndex,
            recoveryRows,
          );
        }
        final recovery = recoveryRows == null
            ? _replaceQueueIds(
                logicalIds,
                startIndex: requestedIndex,
                autoPlay: resumePlaying,
                expandMatchFlows: false,
                inPlayOrder: true,
              )
            : _replaceQueueRows(
                recoveryRows,
                startIndex: recoveryIndex,
                autoPlay: resumePlaying,
                expandMatchFlows: false,
                inPlayOrder: true,
              );
        unawaited(
          recovery.catchError((Object error, StackTrace stack) {
            AppLogger.warning('Navigation fallback failed: $error');
          }),
        );
      } on Object catch (error, stackTrace) {
        if (!_isActiveLoadGeneration(generation)) return;
        await failNavigation(error, stackTrace);
      } finally {
        // No await otherwise: the next command must not see this one in flight.
        // A queue cleared since stays cleared.
        if (_incoming != null &&
            farJumpRestore != null &&
            !rebuildLanded &&
            clears == _queueClears) {
          await _restoreBehindIncomingQueue(farJumpRestore);
        }
        if (_navigationInFlightRevision == decision.revision) {
          _navigationInFlightRevision = null;
        }
      }
    });
    // A navigation cancelled before its callback ran never reaches the
    // finally above and would leave the lane's background allowance off.
    // Intent was admitted synchronously above. Awaiting queue fill here would
    // make every button press wait for unrelated playlist insertion work.
    // Errors still reach the zone handler through this one chain.
    unawaited(
      work.whenComplete(() {
        if (_navigationInFlightRevision == decision.revision) {
          _navigationInFlightRevision = null;
        }
      }),
    );
    return Future<void>.value();
  }

  /// Puts back the queue a far jump replaced when its target could not load,
  /// and loads it into the player at the song that was playing.
  Future<void> _restoreQueueAfterFailedJump(
    _QueueRestorePoint restore,
    OperationToken token,
  ) async {
    _clearQueueReplacementMetadataAnchor();
    _clearPendingLogicalQueue();
    final unchanged =
        _deferredHead.length == restore.head.length &&
        _deferredTail.length == restore.tail.length &&
        listEquals(
          _queueItems.map((item) => item.id).toList(growable: false),
          restore.items.map((item) => item.id).toList(growable: false),
        );
    // A restored queue is not in the player until it is played.
    if (unchanged &&
        (_restoredQueueIndex != null ||
            !_queueUnheld && _sequenceMatchesQueue(_player))) {
      return;
    }
    _restoreQueueLists(restore);
    // Never played: Play still loads it.
    if (restore.restored != null) return;
    // A newer command owns playback: the old queue loads but does not start.
    await _reloadQueueAfterTimeout(
      restore.capture,
      // The player still publishes the failed target; a second copy of it in
      // the old queue must not take the old song's place.
      playingSongId: restore.items
          .elementAtOrNull(restore.capture.index ?? 0)
          ?.id,
      token: token,
    );
  }

  /// A far jump that failed under a queue now coming over the old one: the old
  /// one is listed whole at its old row again, unplayed. The player is left to
  /// what is coming.
  Future<void> _restoreBehindIncomingQueue(_QueueRestorePoint restore) async {
    if (_disposeHandlerStarted) return;
    // It loaded after all: the player holds the jumped queue.
    if (!_queueUnheld &&
        _sequenceMatchesQueue(_player) &&
        _player.processingState != ProcessingState.idle) {
      return;
    }
    _restoreQueueLists(restore);
    if (restore.restored case final place?) {
      // One start row: the restored one.
      _unlandedRow = null;
      _restoredQueueIndex = place.index;
      _restoredQueuePosition = place.position;
    } else {
      // It was in the player: Play loads it anew at its row, from 0:00, and
      // passes over offline songs, where a restore from disk refuses them all.
      _unlandedRow = restore.head.length + (restore.capture.index ?? 0);
    }
    await _saveListedQueue();
  }

  /// The queue lists and the player's place in them. A player that does not
  /// hold them (a load superseded before its song landed, or one that failed
  /// and left it empty) is at the queue's own start row and saved place while
  /// that is loading, else at the current song's row or their first item, from
  /// the start.
  _QueueRestorePoint _currentQueueRestorePoint({
    List<String> missing = const <String>[],
  }) {
    final held = !_queueUnheld && _sequenceMatchesQueue(_player);
    // Still being loaded: the row is the queue's, not a failed target's, and a
    // restored queue keeps its saved place.
    final unlanded = _unlandedRow;
    final loadingRow = unlanded == null
        ? null
        : unlanded - _deferredHead.length;
    final loadingAt =
        unlanded == null || _restoredQueuePosition == Duration.zero
        ? null
        : _restoredQueuePosition;
    final restored = _restoredQueueIndex == null
        ? null
        : (index: _restoredQueueIndex!, position: _restoredQueuePosition);
    final currentRow = math.max(
      0,
      _queueItems.indexWhere((item) => item.id == _currentMediaItem?.id),
    );
    return _QueueRestorePoint(
      head: List<_DeferredQueueEntry>.of(_deferredHead),
      items: List<MediaItem>.of(_queueItems),
      tail: List<_DeferredQueueEntry>.of(_deferredTail),
      capture: (
        index: held
            ? _player.currentIndex
            : restored?.index ?? loadingRow ?? currentRow,
        position: held
            ? _player.position
            : restored?.position ?? loadingAt ?? Duration.zero,
        playing: _player.playing,
      ),
      missing: missing,
      restored: restored,
      restoredAt: loadingAt,
    );
  }

  /// Puts back the queue lists [restore] captured, without touching the
  /// player.
  void _restoreQueueLists(_QueueRestorePoint restore) {
    if (_incoming == null) _clearQueueReplacementMetadataAnchor();
    _listQueue(
      takesIncoming: false,
      items: restore.items,
      head: restore.head,
      tail: restore.tail,
      start: restore.capture.index ?? 0,
      restoredAt: restore.restoredAt,
    );
    if (restore.restored case final place?) {
      _unlandedRow = null;
      _restoredQueueIndex = place.index;
      _restoredQueuePosition = place.position;
    }
  }

  /// Puts the logical queue into [order] (every queued song, the current one
  /// at logical index [newCurrent]) without interrupting the current song,
  /// now at logical index [current]. The Dart queue holds every song at each
  /// step, and each native call follows it. The
  /// usual window is materialised around the current song; for a long queue
  /// older songs wait in the deferred head and later ones in the tail.
  Future<bool> _rearrangeQueue(
    List<_DeferredQueueEntry> order, {
    required int current,
    required int newCurrent,
    required OperationToken token,
  }) async {
    if (_queueUnheld) {
      await _editUnheld('rearrange queue', (queued, _) {
        queued.setAll(0, order);
        return newCurrent;
      });
      return true;
    }
    final restore = _QueueRestorePoint(
      head: List<_DeferredQueueEntry>.of(_deferredHead),
      items: List<MediaItem>.of(_queueItems),
      tail: List<_DeferredQueueEntry>.of(_deferredTail),
      capture: (
        index: _player.currentIndex,
        position: _player.position,
        playing: _player.playing,
      ),
      missing: const <String>[],
    );
    try {
      final materialisedCurrent = current - _deferredHead.length;
      final before = order.sublist(0, newCurrent);
      final logicalIds = _logicalQueueIds;
      final keepHistory =
          newCurrent == current &&
          Iterable<int>.generate(current)
              .every((i) => logicalIds[i] == before[i].id);
      // All but the current song (and a history that stays) leaves the player
      // and waits in the deferred head and tail in its new order.
      await _cutPlayerTo(
        keepHistory ? 0 : materialisedCurrent,
        materialisedCurrent + 1,
        head: keepHistory ? List.of(_deferredHead) : before,
        tail: order.sublist(newCurrent + 1),
        token: token,
        context: 'shuffle order',
      );
      if (!keepHistory) {
        try {
          await _releaseHead(
            count: _shouldDeferTail(order.length)
                ? _queueWindow.behind
                : before.length,
            token: token,
          );
        } on PlaybackSourceTemporarilyUnavailableException {
          // Unplayable-for-now songs stay deferred; Previous retries later.
        }
      }
      final total =
          _deferredHead.length + _queueItems.length + _deferredTail.length;
      try {
        await _releaseTail(
          count: _shouldDeferTail(total)
              ? _queueWindow.ahead
              : _deferredTail.length,
          token: token,
        );
      } on PlaybackSourceTemporarilyUnavailableException {
        // Unplayable-for-now songs stay deferred; releases retry later.
      }
    } on PlaybackLoadTimeoutException {
      // Timed edits reload the partly edited queue. Restore the original
      // lists and current occurrence before rolling the shuffle mode back.
      await _player.pause();
      _restoreQueueLists(restore);
      await _reloadQueueAfterTimeout(restore.capture);
      return false;
    }
    _afterQueueEdit(context: 'shuffle order');
    return true;
  }

  bool get _shouldStartNextShufflePass =>
      _shownShuffle &&
      _shownRepeat == LoopMode.all &&
      _logicalQueueIds.length > 1 &&
      _logicalCurrentIndex == _logicalQueueIds.length - 1;

  /// All forward wraps share one shuffle and keep the original ranks intact.
  /// [isNext]: a pressed Next or a passed-over song, which moves on even when
  /// no new pass can start
  /// (another song landed meanwhile, or the player does not hold the queue).
  Future<void> _startNextShufflePass({
    bool crossfade = false,
    bool shouldPlay = true,
    bool isNext = false,
    Duration delayBeforeFade = Duration.zero,
  }) => _nextShufflePass ??= _runNextShufflePass(
    crossfade: crossfade,
    shouldPlay: shouldPlay,
    isNext: isNext,
    delayBeforeFade: delayBeforeFade,
  ).whenComplete(() => _nextShufflePass = null);

  Future<void> _runNextShufflePass({
    required bool crossfade,
    required bool shouldPlay,
    required bool isNext,
    required Duration delayBeforeFade,
  }) async {
    final generation = _activeLoadGeneration;
    final transport = _transportGeneration;
    bool stillWanted() =>
        _isActiveLoadGeneration(generation) &&
        _isCurrentTransportIntent(transport);
    int? target;
    try {
      await _enqueueQueueEdit(leaves: null, (token) async {
        if (!stillWanted() || !_shuffleEnabled) return;
        final entries = _logicalQueueEntries();
        final current = _logicalCurrentIndex;
        if (current == null) return;
        if (_queueUnheld || current != entries.length - 1) {
          if (isNext) target = (current + 1) % entries.length;
          return;
        }
        final finished = entries[current];
        final starts = <int>[
          for (var i = 0; i < entries.length; i++)
            if (entries[i].id != finished.id) i,
        ];
        // A queue consisting of one repeated song has no different start.
        final start = starts.isEmpty
            ? 0
            : starts[_shuffleRandom.nextInt(starts.length)];
        final order = shuffledFromStart(entries, start, _shuffleRandom);
        if (crossfade) {
          // Native completion must still stop here if deck preparation fails.
          order.remove(finished);
          order.add(finished);
        }
        if (order.length > 2 && listEquals(order, entries)) {
          // Do not reuse an entire pass just because the random draw matched.
          final other = order.indexWhere(
            (entry) => entry.id != order.first.id && entry.id != finished.id,
            1,
          );
          if (other >= 0) {
            final item = order[0];
            order[0] = order[other];
            order[other] = item;
          }
        }
        _cancelCrossfade();
        final rearranged = await _rearrangeQueue(
          order,
          current: current,
          newCurrent: order.indexOf(finished),
          token: token,
        );
        if (rearranged) target = 0;
        token.checkCancelled();
      });
    } on OperationCancelledException {
      return;
    }
    final row = target;
    if (row == null || !stillWanted() || !_shuffleEnabled) return;
    _navigationIntent.reset();
    if (crossfade && _deferredHead.isEmpty) {
      await _startCrossfade(
        0,
        delayBeforeFade: delayBeforeFade,
        startsNextPass: true,
      );
    } else {
      await _applyNavigationDecision(
        _navigationIntent.select(row),
        logicalIds: _logicalQueueIds,
        shouldPlay: shouldPlay,
        context: 'shuffle next pass',
        passOver: 1,
      );
    }
  }

  void _emitTransportVisualCue(
    TransportVisualIntent intent, {
    required String? fromSongId,
  }) {
    if (_transportVisualCueController.isClosed) {
      return;
    }
    _transportVisualCueController.add(
      TransportVisualCue(
        token: ++_transportVisualCueToken,
        intent: intent,
        fromSongId: fromSongId,
      ),
    );
  }
}
