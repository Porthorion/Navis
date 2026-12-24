part of 'navis_audio_handler.dart';

// The ramp ends this long before the outgoing song, and is not worth starting
// when it would be shorter than the minimum.
const int _crossfadeEndMarginMs = 100;
const int _crossfadeMinRampMs = 500;

extension _NavisCrossfade on NavisAudioHandler {
  NavisPlayer _newCrossfadePlayer() =>
      _crossfadePlayerFactory?.call() ?? _buildBaseAudioPlayer();

  bool get _isRepeatOneCrossfade =>
      _isCrossfading &&
      _desiredLoopMode == LoopMode.one &&
      _crossfadeTargetIndex == _player.currentIndex;

  /// The fading-out deck has gapless-advanced into the song the incoming deck
  /// is already playing. Its index and position are not the audible ones.
  bool get _outgoingAdvancedMidFade =>
      _isCrossfading &&
      _desiredLoopMode != LoopMode.one &&
      identical(_player, _crossfadeOutgoing?.deck) &&
      _player.currentIndex == _crossfadeTargetIndex;

  /// The song on the playing deck during a fade: the outgoing one, or after
  /// the decks swap the incoming one. Not the resolved one, which can already
  /// name a waiting pick.
  MediaItem? get _fadingDeckItem {
    final outgoing = _crossfadeOutgoing;
    if (outgoing != null && identical(_player, outgoing.deck)) {
      return outgoing.from.mediaItem;
    }
    return _nativeItemAt(_player.currentIndex);
  }

  /// Silences the outgoing deck and brings the incoming one to full volume
  /// before the hand-over awaits anything: the outgoing deck is playing the
  /// next song, and the early hand-over stopped the ramp mid-way.
  void _jumpToIncomingVolume() {
    final target = _replayGainVolumeFor(
      _queueItems.elementAtOrNull(_crossfadeTargetIndex ?? _queueItems.length),
    );
    void log(Object error, StackTrace stack) => AppLogger.warning(
      'Cross-fade early volume write failed: $error\n$stack',
    );
    unawaited(_setVolumeIfChanged(_player, 0).catchError(log));
    final incoming = _crossfadePlayer;
    if (incoming != null) {
      unawaited(_setVolumeIfChanged(incoming, target).catchError(log));
    }
  }

  /// The position to show and save. While the outgoing deck has advanced
  /// mid-fade, its own position belongs to the next song (about 0), so the
  /// outgoing song stays at its end until the hand-over.
  Duration get _transportPosition => _outgoingAdvancedMidFade
      ? _effectivePlaybackDuration(_crossfadeOutgoing!.from.mediaItem)
      : _unlandedRow != null
      // A restored queue's saved place; zero for a new one.
      ? _restoredQueuePosition
      : _player.position;

  /// Returns the effective queue index of the next track, accounting for
  /// shuffle and loop modes. Returns `null` when there is no next track.
  int? _getNextEffectiveIndex() =>
      _queueItems.isEmpty ? null : _nextEffectiveIndexOf(_player);

  /// The index [deck] plays after its current song, by its own loop mode and
  /// play order, or null at the end of its queue.
  int? _nextEffectiveIndexOf(NavisPlayer deck) {
    final currentIndex = deck.currentIndex;
    if (currentIndex == null) {
      return null;
    }

    if (deck.loopMode == LoopMode.one) {
      return currentIndex;
    }

    final effectiveIndices = deck.effectiveIndices;
    if (effectiveIndices.isEmpty) {
      return null;
    }

    final positionInOrder = effectiveIndices.indexOf(currentIndex);
    if (positionInOrder < 0) {
      return null;
    }

    if (positionInOrder < effectiveIndices.length - 1) {
      return effectiveIndices[positionInOrder + 1];
    }

    // At the end of the queue – only wrap if looping all.
    if (deck.loopMode == LoopMode.all && effectiveIndices.isNotEmpty) {
      return effectiveIndices.first;
    }
    return null;
  }

  /// Start a cross-fade transition to the track at [nextIndex].
  Future<void> _startCrossfade(
    int nextIndex, {
    required Duration delayBeforeFade,
    bool startsNextPass = false,
  }) async {
    final cfPlayer = _crossfadePlayer;
    if (_isCrossfading || cfPlayer == null) {
      return;
    }
    _crossfadeDisabledReason = null;
    _crossfadeLocalOnlyDeck = !_readRuntimeSettings().crossfadeAllowStreaming;
    _isCrossfading = true;
    _crossfadeHandoffInProgress = false;
    _crossfadeIndexSuppressed = false;
    _crossfadeRampMs = 0;
    _crossfadeTargetIndex = nextIndex;
    final from = _resolveCurrentQueueMetadata();
    _crossfadeOutgoing = (deck: _player, from: from);
    final fromPosition = _player.position;
    final sessionToken = ++_crossfadeSessionToken;
    _crossfadeActiveTransitionId = sessionToken;
    _crossfadePrewarmLatencyMs = null;
    _crossfadeFadeStartedAt = null;
    final prewarmStopwatch = Stopwatch()..start();
    AppLogger.debug(
      'Cross-fade start: from=${_player.currentIndex} to=$nextIndex '
      'duration=${_crossfadeDurationSeconds}s token=$sessionToken',
    );

    try {
      await _prepareInactiveDeckForCrossfade(
        player: cfPlayer,
        nextIndex: nextIndex,
      ).timeout(_playerLoadTimeout);
      prewarmStopwatch.stop();
      _crossfadePrewarmLatencyMs = prewarmStopwatch.elapsedMilliseconds;
      if (!_isCrossfadeSessionActive(sessionToken, nextIndex)) {
        return;
      }
      if (_isRepeatOneCrossfade && _player.position < fromPosition) {
        // The native loop won the race with preparation. Retry at its next
        // ending instead of overlapping two starts of the song.
        _cancelCrossfade();
        return;
      }
      final fadeDelay = _isRepeatOneCrossfade && delayBeforeFade > Duration.zero
          ? _effectivePlaybackDuration(from.mediaItem) -
                _player.position -
                Duration(seconds: _crossfadeDurationSeconds)
          // The outgoing song kept playing while the deck prepared.
          : delayBeforeFade - prewarmStopwatch.elapsed;
      if (fadeDelay > Duration.zero) {
        AppLogger.debug(
          'Cross-fade prewarm ready: delaying fade start by '
          '${fadeDelay.inMilliseconds}ms '
          '(target=$nextIndex token=$sessionToken).',
        );
        await Future<void>.delayed(fadeDelay);
      }
      if (!_isCrossfadeSessionActive(sessionToken, nextIndex)) {
        return;
      }
      if (_isRepeatOneCrossfade && _player.position < fromPosition) {
        _cancelCrossfade();
        return;
      }
      // An edit during the delay can move the songs or the next one.
      if (!_incomingDeckMatchesQueue(cfPlayer, nextIndex) ||
          cfPlayer.currentIndex != (_crossfadeLocalOnlyDeck ? 0 : nextIndex) ||
          (startsNextPass
              ? !_shuffleEnabled ||
                    _desiredLoopMode != LoopMode.all ||
                    _logicalCurrentIndex != _logicalQueueIds.length - 1
              : _getNextEffectiveIndex() != nextIndex)) {
        throw StateError('The queue changed before the cross-fade started.');
      }
      if (_isRepeatOneCrossfade) {
        // The outgoing play can end without another native playback event.
        // Check its threshold before the native loop resets its position.
        _handleScrobbleSignals();
      }
      _armCrossfadeFallbackTimeout(
        nextIndex: nextIndex,
        sessionToken: sessionToken,
      );
      // play() completes on pause/end, so observe its errors without awaiting
      // that lifetime. The fade timer waits for playing + ready before ramping.
      unawaited(
        cfPlayer.play().catchError((Object error, StackTrace stack) {
          if (_isCrossfadeSessionActive(sessionToken, nextIndex)) {
            _failCrossfade('incoming_play_failed', error, stack);
          }
        }),
      );
      AppLogger.debug(
        'Cross-fade secondary player started: '
        'target=$nextIndex sourceKind=deckMirror token=$sessionToken',
      );
      _startCrossfadeFadeLoop(
        cfPlayer: cfPlayer,
        nextIndex: nextIndex,
        sessionToken: sessionToken,
      );
    } on Object catch (error, stackTrace) {
      if (_isCrossfadeSessionActive(sessionToken, nextIndex)) {
        final fromIndex = from.currentIndex;
        final fromSongId = from.mediaItem?.id;
        if (fromIndex != null && fromSongId != null) {
          _crossfadeFailedFrom = (index: fromIndex, songId: fromSongId);
        }
        if (_crossfadeLocalOnlyDeck &&
            error is PlaybackSourceTemporarilyUnavailableException) {
          _crossfadeDisabledReason = 'cellular';
          _cancelCrossfade();
          return;
        }
        _crossfadeLastFailure = 'prewarm_failed:${error.runtimeType}';
        AppLogger.warning(
          'Cross-fade start failed. Degrading to gapless transition. '
          '$error\n$stackTrace',
        );
        _emitCrossfadeMetric(
          transitionId: sessionToken,
          targetIndex: nextIndex,
          phase: 'prewarm_failed',
          fallbackReason: 'prewarm_failed',
          canceledReason: error.runtimeType.toString(),
        );
        if (error is TimeoutException &&
            identical(_crossfadePlayer, cfPlayer)) {
          // A timed-out native call can finish late. Retire only this deck;
          // the active player must keep its queue and continue gaplessly.
          _crossfadePlayer = _crossfadeEnabled ? _newCrossfadePlayer() : null;
          unawaited(_disposeAbandonedPlayer(cfPlayer));
        }
        _cancelCrossfade();
      }
    }
  }

  bool _isCrossfadeSessionActive(int sessionToken, int nextIndex) {
    return _isCrossfading &&
        _crossfadeSessionToken == sessionToken &&
        _crossfadeTargetIndex == nextIndex;
  }

  void _armCrossfadeFallbackTimeout({
    required int nextIndex,
    required int sessionToken,
  }) {
    _crossfadeFallbackTimer?.cancel();
    final fadeDuration = Duration(seconds: _crossfadeDurationSeconds);
    final timeout = fadeDuration + const Duration(milliseconds: 2000);
    _crossfadeFallbackTimer = Timer(timeout, () {
      if (!_isCrossfadeSessionActive(sessionToken, nextIndex)) {
        return;
      }
      AppLogger.warning(
        'Cross-fade fallback timed out waiting for finalize completion '
        '(target=$nextIndex token=$sessionToken timeout=${timeout.inMilliseconds}ms). '
        'Degrading to gapless.',
      );
      _crossfadeLastFailure = 'finalize_timeout';
      _emitCrossfadeMetric(
        transitionId: sessionToken,
        targetIndex: nextIndex,
        phase: 'timeout',
        fallbackReason: 'finalize_timeout',
      );
      _cancelCrossfade();
    });
  }

  bool _incomingDeckMatchesQueue(NavisPlayer player, int nextIndex) {
    if (!_crossfadeLocalOnlyDeck) return _sequenceMatchesQueue(player);
    return player.sequence.length == 1 &&
        navisNativeSourceSongId(player.sequence.single) ==
            _queueItems.elementAtOrNull(nextIndex)?.id;
  }

  void _failCrossfade(String phase, Object error, StackTrace stack) {
    _crossfadeLastFailure = '$phase:${error.runtimeType}';
    final from = _resolveCurrentQueueMetadata();
    if (from.currentIndex != null && from.mediaItem != null) {
      _crossfadeFailedFrom = (
        index: from.currentIndex!,
        songId: from.mediaItem!.id,
      );
    }
    AppLogger.warning(
      'Cross-fade $phase; continuing gaplessly. $error\n$stack',
    );
    _emitCrossfadeMetric(
      transitionId: _crossfadeActiveTransitionId ?? _crossfadeSessionToken,
      targetIndex: _crossfadeTargetIndex,
      phase: phase,
      fallbackReason: phase,
    );
    _cancelCrossfade();
  }

  void _startCrossfadeFadeLoop({
    required NavisPlayer cfPlayer,
    required int nextIndex,
    required int sessionToken,
  }) {
    final fadeDurationMs = _crossfadeDurationSeconds * 1000;
    var rampMs = fadeDurationMs;
    DateTime? startTime;
    var applying = false;
    _crossfadeFadeTimer?.cancel();
    _crossfadeFadeTimer = Timer.periodic(const Duration(milliseconds: 50), (
      timer,
    ) async {
      if (!_isCrossfadeSessionActive(sessionToken, nextIndex) ||
          !identical(_crossfadePlayer, cfPlayer) ||
          _crossfadeHandoffInProgress) {
        timer.cancel();
        return;
      }
      if (applying) return;
      // playing is intent; ready also confirms the incoming source is loaded.
      // Leave the outgoing deck at full volume while the incoming buffers.
      if (!cfPlayer.playing ||
          cfPlayer.processingState != ProcessingState.ready) {
        if (startTime != null) {
          _failCrossfade(
            'incoming_stalled',
            StateError('Incoming deck became unready.'),
            StackTrace.current,
          );
        }
        return;
      }
      applying = true;
      try {
        if (startTime == null) {
          // Prewarm and start latency eat into the lead: end the ramp before
          // the outgoing song does, or fall back to the gapless advance.
          final remainingMs =
              (_effectivePlaybackDuration(
                        _resolveCurrentQueueMetadata().mediaItem,
                      ) -
                      _player.position)
                  .inMilliseconds;
          rampMs = math.min(
            fadeDurationMs,
            remainingMs - _crossfadeEndMarginMs,
          );
          // The ramp must also end before a short incoming song does, or the
          // deck advances past it while the ramp still runs (unknown: skip).
          final incomingMs = resolveEffectivePlaybackDuration(
            isRadioMode: false,
            mediaDuration: _queueItems.elementAtOrNull(nextIndex)?.duration,
            playerDuration: cfPlayer.duration,
          ).inMilliseconds;
          final tooShortIncoming =
              incomingMs > 0 &&
              incomingMs - cfPlayer.position.inMilliseconds <
                  rampMs + _crossfadeEndMarginMs;
          if (rampMs < _crossfadeMinRampMs || tooShortIncoming) {
            _crossfadeTooLate(nextIndex, sessionToken);
            return;
          }
          _crossfadeRampMs = rampMs;
        }
        startTime ??= DateTime.now();
        _crossfadeFadeStartedAt = startTime;
        final elapsed = DateTime.now().difference(startTime!).inMilliseconds;
        final progress = (elapsed / rampMs).clamp(0.0, 1.0);
        if (!_player.playing && progress < 1) {
          throw StateError('Outgoing deck stopped before the fade ended.');
        }
        // Incoming first: a failed write must not silence the outgoing deck.
        // A user volume or ducking change can land while a native write awaits.
        // Reapply the latest base before advancing to the other deck.
        Future<void> applyVolume(
          NavisPlayer deck,
          MediaItem? item,
          double ramp,
        ) async {
          double target;
          do {
            target = (_replayGainVolumeFor(item) * ramp).clamp(0.0, 1.0);
            await deck.setVolume(target).timeout(_playerControlTimeout);
            if (!_isCrossfadeSessionActive(sessionToken, nextIndex)) return;
          } while (target !=
              (_replayGainVolumeFor(item) * ramp).clamp(0.0, 1.0));
        }

        await applyVolume(cfPlayer, _queueItems[nextIndex], progress);
        if (!_isCrossfadeSessionActive(sessionToken, nextIndex)) return;
        await applyVolume(_player, _fadingDeckItem, 1 - progress);
        if (!_isCrossfadeSessionActive(sessionToken, nextIndex)) return;
        if (progress >= 1) {
          timer.cancel();
          await _finalizeCrossfadeAfterFade(
            nextIndex: nextIndex,
            sessionToken: sessionToken,
            cfPlayer: cfPlayer,
          );
        }
      } on Object catch (error, stack) {
        if (_isCrossfadeSessionActive(sessionToken, nextIndex)) {
          _failCrossfade('fade_failed', error, stack);
        }
      } finally {
        applying = false;
      }
    });
  }

  /// Too little of the outgoing song is left for an audible ramp: continue
  /// gaplessly. Not retried for this occurrence (a repeat-one wrap retries).
  void _crossfadeTooLate(int nextIndex, int sessionToken) {
    final from = _resolveCurrentQueueMetadata();
    if (!_isRepeatOneCrossfade &&
        from.currentIndex != null &&
        from.mediaItem != null) {
      _crossfadeFailedFrom = (
        index: from.currentIndex!,
        songId: from.mediaItem!.id,
      );
    }
    AppLogger.debug(
      'Cross-fade too late for the remaining song; continuing gaplessly '
      '(target=$nextIndex token=$sessionToken).',
    );
    _emitCrossfadeMetric(
      transitionId: sessionToken,
      targetIndex: nextIndex,
      phase: 'too_late',
      fallbackReason: 'too_late',
    );
    _cancelCrossfade();
  }

  Future<void> _finalizeCrossfadeAfterFade({
    required int nextIndex,
    required int sessionToken,
    required NavisPlayer cfPlayer,
  }) async {
    if (!_isCrossfadeSessionActive(sessionToken, nextIndex) ||
        !identical(_crossfadePlayer, cfPlayer)) {
      return;
    }
    AppLogger.debug(
      'Cross-fade finalize: deck swap completion '
      '(current=${_player.currentIndex} target=$nextIndex token=$sessionToken).',
    );
    if (!_isCrossfadeSessionActive(sessionToken, nextIndex) ||
        !identical(_crossfadePlayer, cfPlayer)) {
      return;
    }
    await _completeCrossfade();
  }

  Future<void> _completeCrossfade() async {
    final inFlight = _crossfadeCompletionFuture;
    if (inFlight != null) {
      return await inFlight;
    }
    final future = _completeCrossfadeInternal();
    _crossfadeCompletionFuture = future;
    try {
      await future;
    } finally {
      if (identical(_crossfadeCompletionFuture, future)) {
        _crossfadeCompletionFuture = null;
      }
    }
  }

  Future<void> _completeCrossfadeInternal() async {
    final cfPlayer = _crossfadePlayer;
    final handoffTargetIndex = _crossfadeTargetIndex;
    final transitionId = _crossfadeActiveTransitionId ?? _crossfadeSessionToken;
    final fadeElapsedMs = _crossfadeFadeStartedAt == null
        ? null
        : DateTime.now().difference(_crossfadeFadeStartedAt!).inMilliseconds;
    _crossfadeHandoffInProgress = true;
    _crossfadeFadeTimer?.cancel();
    _crossfadeFadeTimer = null;
    _crossfadeFallbackTimer?.cancel();
    _crossfadeFallbackTimer = null;
    final completionToken = ++_crossfadeSessionToken;
    bool stillWanted() =>
        _isCrossfading && _crossfadeSessionToken == completionToken;

    if (cfPlayer == null) {
      AppLogger.debug(
        'Cross-fade completion skipped: secondary player absent.',
      );
      _emitCrossfadeMetric(
        transitionId: transitionId,
        targetIndex: handoffTargetIndex,
        phase: 'missing_incoming_player',
        fallbackReason: 'incoming_absent',
        fadeElapsedMs: fadeElapsedMs,
      );
      AppLogger.debug(
        'Cross-fade complete: degraded to gapless on main player '
        '(index=${_player.currentIndex}).',
      );
      // The cancel path also replays a withheld outgoing index event.
      _cancelCrossfade();
      _applyReplayGainVolume(forceDuringCrossfade: true);
      return;
    }

    if (!cfPlayer.playing ||
        cfPlayer.processingState != ProcessingState.ready) {
      _failCrossfade(
        'incoming_not_ready',
        StateError('Incoming deck did not start.'),
        StackTrace.current,
      );
      return;
    }

    if (_crossfadeLocalOnlyDeck &&
        handoffTargetIndex != null &&
        _incomingDeckMatchesQueue(cfPlayer, handoffTargetIndex)) {
      try {
        // One load deadline covers lookup, source resolution and native edits.
        // Token checks prevent a timed-out preparation from swapping late.
        await (() async {
          final rows = (await _rowsForDeferredEntries(
            _queueItems.map(_deferredEntryForItem).toList(growable: false),
          )).nonNulls.toList(growable: false);
          if (!stillWanted()) return;
          if (rows.length != _queueItems.length) {
            throw StateError('Queue rows are missing.');
          }
          final prepared = await _prepareQueueItems(
            rows,
            preferLockCaching: true,
          );
          if (!stillWanted()) return;
          // Read after the long resolve, while `_player` is still the outgoing
          // deck: the fill rows become followers of its writers (#672), so the
          // cache keeps one writer per song. The target row is not inserted.
          final writers = _heldLockCacheWriters();
          final sources = [
            for (var i = 0; i < prepared.length; i++)
              if (i != handoffTargetIndex)
                _inactiveDeckSource(prepared[i], writers),
          ];
          if (handoffTargetIndex > 0) {
            await cfPlayer
                .insertAudioSources(0, [
                  for (var i = 0; i < handoffTargetIndex; i++) sources[i],
                ])
                .timeout(_playerControlTimeout);
            if (!stillWanted()) return;
          }
          if (handoffTargetIndex + 1 < prepared.length) {
            await cfPlayer
                .addAudioSources([
                  for (var i = handoffTargetIndex; i < sources.length; i++)
                    sources[i],
                ])
                .timeout(_playerControlTimeout);
            if (!stillWanted()) return;
          }
        })().timeout(_playerLoadTimeout);
      } on Object catch (error, stack) {
        if (stillWanted()) _failCrossfade('handoff_queue_failed', error, stack);
        return;
      }
    }
    if (!_sequenceMatchesQueue(cfPlayer)) {
      // A queue edit the deck missed: keep the active player, which holds the
      // queue, and let it continue gaplessly.
      AppLogger.warning(
        'Cross-fade deck no longer matches the queue '
        '(target=$handoffTargetIndex); keeping the active player.',
      );
      _emitCrossfadeMetric(
        transitionId: transitionId,
        targetIndex: handoffTargetIndex,
        phase: 'deck_mismatch',
        fallbackReason: 'deck_mismatch',
        fadeElapsedMs: fadeElapsedMs,
      );
      _cancelCrossfade();
      _applyReplayGainVolume(forceDuringCrossfade: true);
      return;
    }

    final sw = Stopwatch()..start();
    final outgoingPlayer = _player;
    var listenersNeedRebinding = false;
    try {
      final incomingPlayer = cfPlayer;
      final shouldKeepPlaying =
          outgoingPlayer.playing || incomingPlayer.playing;
      final incoming = _queueItems.elementAtOrNull(
        handoffTargetIndex ?? _queueItems.length,
      );
      final mainTargetVolume = _replayGainVolumeFor(incoming);
      await _setVolumeIfChanged(
        incomingPlayer,
        mainTargetVolume,
      ).timeout(_playerControlTimeout);
      if (!stillWanted()) return;
      await _setVolumeIfChanged(
        outgoingPlayer,
        0,
      ).timeout(_playerControlTimeout);
      if (!stillWanted()) return;

      final repeatingCurrent = _isRepeatOneCrossfade;
      listenersNeedRebinding = true;
      await _disposePlayerListeners();
      if (!stillWanted()) return;
      _player = incomingPlayer;
      // A Next or Previous may still be waiting for the queue lane.
      _lowerHeldGain(incoming);
      _crossfadePlayer = outgoingPlayer;
      _crossfadeIndexSuppressed = false;
      if (_crossfadeLocalOnlyDeck && handoffTargetIndex != null) {
        final incomingItem = incomingPlayer.sequence[handoffTargetIndex].tag;
        if (incomingItem is MediaItem) {
          _queueItems.replaceAt(handoffTargetIndex, incomingItem);
        }
      }
      if (repeatingCurrent) {
        // The queue occurrence is unchanged, but the incoming deck is a new
        // play. Prewarming alone must never start a second scrobble session.
        _updateScrobbleSession(null);
      }
      _anomalies.expect('swap');
      _wirePlayerListeners();
      listenersNeedRebinding = false;
      _rebindRadioMetadataServiceToActivePlayer();
      _handleScrobbleSignals();
      _broadcastPlaybackState();
      _emitSnapshot();
      _scheduleTransportPersistence(context: 'crossfade handoff');
      // The deck swap reports no discontinuity. Repair the song just left;
      // the reopen is the safety net for a handover onto an offset entry
      // (a shuffle pass can start one before its repair).
      _repairDepartedOffsetEntries();
      if (_positionOffsetOf(_resolveCurrentQueueMetadata().mediaItem) >
          Duration.zero) {
        unawaited(seek(Duration.zero));
      }

      try {
        await _crossfadePlayer?.pause();
      } on Object {
        // Best-effort reset only.
      }
      if (!stillWanted()) return;
      await _setVolumeIfChanged(_crossfadePlayer!, 0);
      if (!stillWanted()) return;
      if (shouldKeepPlaying && !_player.playing) {
        unawaited(_playWithFocusRecovery());
      }
      sw.stop();

      AppLogger.debug(
        'Cross-fade complete: deck swap at ${_player.position.inMilliseconds}ms '
        '(swap=${sw.elapsedMilliseconds}ms '
        'currentIndex=${_player.currentIndex} targetIndex=$handoffTargetIndex).',
      );
      _emitCrossfadeMetric(
        transitionId: transitionId,
        targetIndex: handoffTargetIndex,
        phase: 'completed',
        swapLatencyMs: sw.elapsedMilliseconds,
        fadeElapsedMs: fadeElapsedMs,
      );
      _applyReplayGainVolume(forceDuringCrossfade: true);
    } on Object catch (error, stackTrace) {
      if (!stillWanted()) return;
      _crossfadeLastFailure = 'completion_failed:${error.runtimeType}';
      _cancelCrossfade();
      AppLogger.warning('Cross-fade completion failed: $error\n$stackTrace');
      _emitCrossfadeMetric(
        transitionId: transitionId,
        targetIndex: handoffTargetIndex,
        phase: 'completion_failed',
        fallbackReason: 'completion_failed',
        canceledReason: error.runtimeType.toString(),
        fadeElapsedMs: fadeElapsedMs,
      );
    } finally {
      // Supersession or a failed cancellation must not disconnect playback.
      if (listenersNeedRebinding &&
          !_disposeHandlerStarted &&
          identical(_player, outgoingPlayer)) {
        _wirePlayerListeners();
        _rebindRadioMetadataServiceToActivePlayer();
        _broadcastPlaybackState();
        _emitSnapshot();
      }
      if (_crossfadeSessionToken == completionToken) {
        _isCrossfading = false;
        _crossfadeHandoffInProgress = false;
        _crossfadeIndexSuppressed = false;
        // A release skipped during the fade can run now.
        scheduleMicrotask(_maybeReleaseTail);
        _crossfadeTargetIndex = null;
        _crossfadeActiveTransitionId = null;
        _crossfadePrewarmLatencyMs = null;
        _crossfadeFadeStartedAt = null;
        _applyReplayGainVolume(forceDuringCrossfade: true);
      }
    }
  }

  /// Abort an in-progress cross-fade without completing the hand-off.
  void _cancelCrossfade() {
    final hasActiveCrossfade =
        _isCrossfading ||
        _crossfadeFadeTimer != null ||
        _crossfadeFallbackTimer != null ||
        _crossfadeTargetIndex != null;
    if (!hasActiveCrossfade) {
      return;
    }
    _crossfadeFadeTimer?.cancel();
    _crossfadeFadeTimer = null;
    _crossfadeFallbackTimer?.cancel();
    _crossfadeFallbackTimer = null;
    final transitionId = _crossfadeActiveTransitionId ?? _crossfadeSessionToken;
    _crossfadeSessionToken += 1;
    _isCrossfading = false;
    _crossfadeHandoffInProgress = false;
    scheduleMicrotask(_maybeReleaseTail);
    _emitCrossfadeMetric(
      transitionId: transitionId,
      targetIndex: _crossfadeTargetIndex,
      phase: 'canceled',
      canceledReason: 'explicit_cancel',
      fadeElapsedMs: _crossfadeFadeStartedAt == null
          ? null
          : DateTime.now().difference(_crossfadeFadeStartedAt!).inMilliseconds,
    );
    _crossfadeTargetIndex = null;
    _crossfadeActiveTransitionId = null;
    _crossfadePrewarmLatencyMs = null;
    _crossfadeFadeStartedAt = null;
    AppLogger.debug('Cross-fade canceled.');

    final cfPlayer = _crossfadePlayer;
    if (cfPlayer != null) {
      unawaited(
        _setVolumeIfChanged(cfPlayer, 0).catchError((
          Object error,
          StackTrace stack,
        ) {
          _crossfadeLastFailure = 'cancel_volume_failed:${error.runtimeType}';
          AppLogger.warning('Cross-fade cancel mute failed: $error\n$stack');
        }),
      );
      unawaited(
        cfPlayer.pause().catchError((Object error, StackTrace stack) {
          _crossfadeLastFailure = 'cancel_pause_failed:${error.runtimeType}';
          AppLogger.warning('Cross-fade cancel pause failed: $error\n$stack');
        }),
      );
    }

    // Restore the main player's volume to the user-requested level.
    unawaited(
      _writeActiveVolume().catchError((Object error, StackTrace stack) {
        _crossfadeLastFailure = 'restore_volume_failed:${error.runtimeType}';
        AppLogger.warning('Cross-fade volume restore failed: $error\n$stack');
      }),
    );

    if (_crossfadeIndexSuppressed) {
      // The outgoing deck stayed active and has moved on to the next song.
      _crossfadeIndexSuppressed = false;
      final resolved = _resolveCurrentQueueMetadata();
      final item = resolved.mediaItem;
      if (item != null) {
        _setCurrentMediaItem(item);
        _updateScrobbleSession(item, currentIndex: resolved.currentIndex);
        _applyReplayGainVolume();
        _broadcastPlaybackState();
        _emitSnapshot();
        _scheduleTransportPersistence(context: 'crossfade canceled index');
        _maybeReleaseTail();
      }
    }
  }

  Future<void> _prepareInactiveDeckForCrossfade({
    required NavisPlayer player,
    required int nextIndex,
  }) async {
    if (nextIndex < 0 || nextIndex >= _queueItems.length) {
      throw StateError('Next index $nextIndex is out of queue range.');
    }
    if (_crossfadeLocalOnlyDeck) {
      // Load only the incoming local file. Mirroring remote neighbours here
      // would let ExoPlayer prefetch them despite the cellular policy.
      final rows = await _rowsForDeferredEntries([
        _deferredEntryForItem(_queueItems[nextIndex]),
      ]);
      final song = rows.single;
      if (song == null) throw StateError('Incoming song is missing.');
      final source = await _sourceResolver.resolveForSong(
        song,
        allowStreaming: false,
      );
      final incoming = _mediaItemForSong(song, source: source);
      // A new deck is at full volume: mute it before it holds a song.
      await _setVolumeIfChanged(player, 0);
      await player.setAudioSources([
        _withReplayGain(
          source.asClonedAudioSource(tag: incoming),
          incoming,
          record: true,
        ),
      ], initialIndex: 0);
    } else {
      await _syncInactiveDeckQueueFromActive(player, initialIndex: nextIndex);
    }
    try {
      await player.pause();
    } on Object {
      // Best-effort reset only.
    }
    await _setVolumeIfChanged(player, 0);
    if (player.shuffleModeEnabled) {
      await player.setShuffleModeEnabled(false);
    }
    if (player.loopMode != _player.loopMode) {
      await player.setLoopMode(_player.loopMode);
    }
    await _applyAdjustmentsToPlayer(player, _appliedAdjustments);
    await player.seek(
      Duration.zero,
      index: _crossfadeLocalOnlyDeck ? 0 : nextIndex,
    );
    // The deck was inactive, so every earlier boost message missed it. Give it
    // the incoming song's own boost before play(), or the fade runs unboosted
    // and steps up at the hand-over.
    if (replayGainBoostSupported || replayGainInPipeline) {
      await _sendReplayGainLevelsTo(player).catchError((Object error) {
        AppLogger.debug('Cross-fade deck boost could not be sent: $error');
      });
    }
  }

  /// Loads the materialised queue onto the inactive deck unless it already
  /// holds exactly that queue. Queue edits do not wait for a cross-fade, so an
  /// edit that lands while the deck loads makes the loaded list stale: the
  /// deck is loaded once more, and if the queue moves again this throws (the
  /// fade then degrades to a gapless transition).
  Future<void> _syncInactiveDeckQueueFromActive(
    NavisPlayer player, {
    required int initialIndex,
  }) async {
    if (player.processingState != ProcessingState.idle &&
        _sequenceMatchesQueue(player)) {
      return;
    }
    for (var attempt = 0; ; attempt++) {
      final structure = _queueItems.structureRevision;
      await _loadInactiveDeck(player, initialIndex: initialIndex);
      if (_queueItems.structureRevision == structure &&
          _sequenceMatchesQueue(player)) {
        return;
      }
      if (attempt > 0 || _getNextEffectiveIndex() != initialIndex) {
        throw StateError('The queue changed while the cross-fade deck loaded.');
      }
      _crossfadePhaseCounts['deck_resynced'] =
          (_crossfadePhaseCounts['deck_resynced'] ?? 0) + 1;
    }
  }

  Future<void> _loadInactiveDeck(
    NavisPlayer player, {
    int? initialIndex,
  }) async {
    if (_queueItems.isEmpty) {
      await player.setAudioSources(const <AudioSource>[]);
      return;
    }
    final orderedSongs = (await _rowsForDeferredEntries(
      _queueItems.map(_deferredEntryForItem).toList(growable: false),
    )).nonNulls.toList(growable: false);
    if (orderedSongs.length != _queueItems.length) {
      throw StateError(
        'Inactive deck queue sync failed due to missing song metadata.',
      );
    }
    final prepared = await _prepareQueueItems(
      orderedSongs,
      preferLockCaching: true,
    );
    final resolvedInitialIndex = (initialIndex ?? _player.currentIndex ?? 0)
        .clamp(0, math.max(0, prepared.length - 1))
        .toInt();
    // Read after the long resolve, so it reflects what the active deck holds
    // now. Rebuilding a parked deck that holds followers cancels nothing (the
    // retain flag); one that holds unflagged writers (after a clone
    // fallback) cancels their range fetches once, see docs/architecture.md.
    final writers = _heldLockCacheWriters();
    final inactiveSources = prepared.indexed
        .map(
          (e) => _inactiveDeckSource(
            e.$2,
            writers,
            record: e.$1 == resolvedInitialIndex,
          ),
        )
        .toList(growable: false);
    // A new deck is at full volume: mute it before it holds a song.
    await _setVolumeIfChanged(player, 0);
    try {
      await player.setAudioSources(
        inactiveSources,
        preload: true,
        initialIndex: resolvedInitialIndex,
      );
    } on Object catch (error, stackTrace) {
      _markPreparedLockCachingBypassed(
        prepared,
        reason: 'inactive deck sync failed',
      );
      AppLogger.warning(
        'Inactive deck sync failed with lock-cached sources. '
        'Retrying with direct streams only. $error\n$stackTrace',
      );
      final directPrepared = await _prepareQueueItems(
        orderedSongs,
        preferLockCaching: false,
      );
      final directSources = directPrepared.indexed
          .map(
            (e) => _withReplayGain(
              e.$2.source.asClonedAudioSource(tag: e.$2.mediaItem),
              e.$2.mediaItem,
              record: e.$1 == resolvedInitialIndex,
            ),
          )
          .toList(growable: false);
      await player.setAudioSources(
        directSources,
        preload: true,
        initialIndex: resolvedInitialIndex,
      );
    }
    await _setVolumeIfChanged(player, 0);
    await player.pause();
  }

  /// How many rows of [deck] are lock-cache writers, followers of one, plain
  /// copies of a lock-cached song (the #653 bug state: a second origin
  /// request, no cache) and other sources (local files, direct streams).
  Map<String, int> _deckSourceCounts(NavisPlayer deck) {
    var writer = 0, follower = 0, copy = 0, other = 0;
    for (final source in deck.sequence) {
      switch (source) {
        // ignore: experimental_member_use, reason: as above.
        case LockCachingAudioSource():
          writer++;
        case LockCacheFollowerSource():
          follower++;
        default:
          final tag = source.tag;
          if (tag is MediaItem &&
              tag.extras?['sourceKind'] ==
                  PlaybackSourceKind.lockCachedStream.name) {
            copy++;
          } else {
            other++;
          }
      }
    }
    return {
      'writer': writer,
      'follower': follower,
      'copy': copy,
      'other': other,
    };
  }

  void _emitCrossfadeMetric({
    required int transitionId,
    required int? targetIndex,
    required String phase,
    int? swapLatencyMs,
    int? fadeElapsedMs,
    String? fallbackReason,
    String? canceledReason,
  }) {
    final metric = CrossfadeTransitionMetric(
      transitionId: transitionId,
      targetIndex: targetIndex,
      phase: phase,
      platform: defaultTargetPlatform.name,
      backend: _isDesktopRuntime ? 'just_audio_media_kit' : 'just_audio_native',
      sourceKind:
          (targetIndex != null &&
              targetIndex >= 0 &&
              targetIndex < _queueItems.length)
          ? (_queueItems[targetIndex].extras?['sourceKind'] as String?)
          : null,
      format:
          (targetIndex != null &&
              targetIndex >= 0 &&
              targetIndex < _queueItems.length)
          ? (_queueItems[targetIndex].extras?['resolvedFormat'] as String?)
          : null,
      sampleRate:
          (targetIndex != null &&
              targetIndex >= 0 &&
              targetIndex < _queueItems.length)
          ? (_queueItems[targetIndex].extras?['sampleRate'] as int?)
          : null,
      prewarmLatencyMs: _crossfadePrewarmLatencyMs,
      fadeDurationMs: _crossfadeDurationSeconds * 1000,
      fadeElapsedMs: fadeElapsedMs,
      swapLatencyMs: swapLatencyMs,
      fallbackReason: fallbackReason,
      canceledReason: canceledReason,
    );
    _crossfadePhaseCounts[phase] = (_crossfadePhaseCounts[phase] ?? 0) + 1;
    AppLogger.debug('Cross-fade metric: ${metric.toDebugString()}');
  }

  Future<void> _clearInactiveDeckForQueueChange({
    int generation = 0,
    String? songId,
  }) async {
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck == null) {
      return;
    }
    // Do not mirror the active queue at its current index. Two
    // LockCachingAudioSource instances would then own the same `.part` file.
    // The inactive deck is populated lazily at the next-track index when a
    // crossfade approaches.
    if (generation > 0) {
      await _runTimedPlayerOperation(
        generation: generation,
        operation: 'inactive deck clear',
        action: () => inactiveDeck.setAudioSources(const <AudioSource>[]),
        songId: songId,
      );
    } else {
      await inactiveDeck.setAudioSources(const <AudioSource>[]);
    }
    await inactiveDeck.setLoopMode(_player.loopMode);
    await _applyAdjustmentsToPlayer(inactiveDeck, _appliedAdjustments);
    await _setVolumeIfChanged(inactiveDeck, 0);
    await inactiveDeck.pause();
  }

  Future<void> _disposeInactiveCrossfadeDeck() async {
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck == null) {
      return;
    }
    _crossfadePlayer = null;
    try {
      await inactiveDeck.pause();
    } on Object {
      // Best-effort shutdown only.
    }
    await _setVolumeIfChanged(inactiveDeck, 0);
    try {
      await inactiveDeck.dispose();
    } on Object {
      // Best-effort shutdown only.
    }
  }
}
