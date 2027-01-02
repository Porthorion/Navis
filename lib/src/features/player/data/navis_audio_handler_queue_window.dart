part of 'navis_audio_handler.dart';

extension _NavisQueueWindow on NavisAudioHandler {
  /// Every queued song id in play order: the materialised queue followed by
  /// the deferred tail, or the requested order while a replacement loads.
  /// Cached per revision so playback events do not rebuild it.
  List<String> get _logicalQueueIds {
    final pending = _pendingLogicalQueueSongIds;
    if (pending != null) return pending;
    final cached = _logicalIdsCache;
    if (cached != null &&
        _logicalIdsQueueRevision == _queueItems.revision &&
        _logicalIdsTailRevision == _deferredTail.revision &&
        _logicalIdsHeadRevision == _deferredHead.revision) {
      return cached;
    }
    final ids = List<String>.unmodifiable(<String>[
      for (final entry in _deferredHead) entry.id,
      for (final item in _queueItems) item.id,
      for (final entry in _deferredTail) entry.id,
    ]);
    _logicalIdsCache = ids;
    _logicalIdsQueueRevision = _queueItems.revision;
    _logicalIdsTailRevision = _deferredTail.revision;
    _logicalIdsHeadRevision = _deferredHead.revision;
    return ids;
  }

  /// The list an edit pressed now counts its rows in, while a load can still
  /// leave songs out of it. Null when the rows are taken as they are.
  List<String>? get _askedQueue =>
      _draggedQueue ??
      (_restoredQueueIndex != null || _pendingLogicalQueueSongIds != null
          ? _logicalQueueIds
          : null);

  /// Where the song on [row] of [asked] is now. Null when it has left.
  int? _rowOfAsked(List<String>? asked, int row) {
    if (asked == null || row < 0 || row >= asked.length) return row;
    final now = _logicalQueueIds;
    final id = _canonicalSongId(asked[row]);
    var copies = asked
        .take(row)
        .where((other) => _canonicalSongId(other) == id)
        .length;
    for (var i = 0; i < now.length; i++) {
      if (_canonicalSongId(now[i]) == id && copies-- == 0) return i;
    }
    // Renamed with no alias, or left out.
    return now.length >= asked.length ? row : null;
  }

  /// Drops every deferred song on both sides, for a queue that is being
  /// replaced or cleared, and restores the user's repeat mode and release
  /// backoff.
  Future<void> _clearDeferredTail() async {
    _smartNeighbours.clear();
    _deferredTail.clear();
    _deferredHead.clear();
    _tailReleaseFailures = 0;
    _tailReleaseRetryAt = null;
    await _syncNativeLoopMode();
  }

  _DeferredQueueEntry _deferredEntryFor(SongsTableData song) =>
      _DeferredQueueEntry(song.id, song.isExternal ? song : null);

  /// The deferred form of a materialised item, keeping a remote row.
  _DeferredQueueEntry _deferredEntryForItem(MediaItem item) =>
      _DeferredQueueEntry(item.id, _remoteRows[item.id]);

  /// Every queued song in logical order, as deferred entries.
  List<_DeferredQueueEntry> _logicalQueueEntries() => <_DeferredQueueEntry>[
    ..._deferredHead,
    for (final item in _queueItems) _deferredEntryForItem(item),
    ..._deferredTail,
  ];

  /// The logical index of materialised index [index].
  int? _logicalIndexOf(int? index) =>
      index == null ? null : index + _deferredHead.length;

  /// The logical index of the current song.
  int? get _logicalCurrentIndex =>
      _logicalIndexOf(_resolveCurrentQueueMetadata().currentIndex);

  void _rememberRemoteRow(SongsTableData song) {
    if (!song.isExternal) return;
    _remoteRows[song.id] = song;
    if (_remoteRows.length > 2 * _queueItems.length + 64) {
      final materialised = <String>{for (final item in _queueItems) item.id};
      _remoteRows.removeWhere(
        (id, _) => id != song.id && !materialised.contains(id),
      );
    }
  }

  bool _shouldDeferTail(int queueLength) =>
      queueLength > _queueWindow.deferThreshold;

  /// Native Repeat All requires a complete, unshuffled queue. Navis owns
  /// shuffled passes and wraps across deferred songs itself.
  Future<void> _syncNativeLoopMode() async {
    final native =
        _desiredLoopMode == LoopMode.all &&
            ((_shuffleEnabled && _logicalQueueIds.length > 1) ||
                _pendingLogicalQueueSongIds != null ||
                _openFill != null ||
                _deferredTail.isNotEmpty ||
                _deferredHead.isNotEmpty)
        ? LoopMode.off
        : _desiredLoopMode;
    // The warm mute pins the playing deck to its song, so it can neither
    // advance onto a silent origin nor finish the queue while silent.
    final pinned = _warmMuted ? LoopMode.one : native;
    if (_player.loopMode != pinned) {
      await _player.setLoopMode(pinned);
    }
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck != null && inactiveDeck.loopMode != native) {
      await inactiveDeck.setLoopMode(native);
    }
  }

  /// Desktop: just_audio starts a new player. It applies an edit made then
  /// twice: with the list it loads, and once the player runs. The player is
  /// idle first, so an idle one counts too. [_maybeReleaseTail] runs again once
  /// it is ready: the index stream emits with every player event.
  bool get _playerMayBeStarting =>
      _filesCanStream &&
      switch (_player.processingState) {
        ProcessingState.idle || ProcessingState.loading => true,
        _ => false,
      };

  bool _shouldReleaseTail() {
    if (_deferredTail.isEmpty ||
        _playerMayBeStarting ||
        _prematureTranscodeDeparture != null ||
        _radioStation != null ||
        _pendingLogicalQueueSongIds != null ||
        _isLoading ||
        _isCrossfading ||
        _crossfadeHandoffInProgress ||
        // A quiet stop on a failed song leaves its player without sources;
        // appending would number the tail from the wrong song. Play reloads
        // the queue around the current song.
        _player.audioSources.isEmpty) {
      return false;
    }
    final retryAt = _tailReleaseRetryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return false;
    final current = _player.currentIndex ?? 0;
    return _queueItems.length - 1 - current < _queueWindow.lowWater &&
        // A fill that was cut off can leave a player without the queue; a
        // release would fail and retry for ever.
        _sequenceMatchesQueue(_player);
  }

  /// Seeks the active player to [index] from the start. ExoPlayer reports a
  /// seek out of `completed` first as `completed` at the new index and
  /// position 0, which the playback events and the load epilogue would read
  /// as that song ending (#374), so the seek is noted until the player leaves
  /// `completed`.
  ///
  /// The desktop adapter's `seek` returns once mpv accepts the jump, but
  /// media_kit reports the new index from a later property event (#509). The
  /// index is awaited here, so callers that read `currentIndex` right after
  /// (the navigation reload fallback) do not take the old index for a seek
  /// that failed.
  ///
  /// Android answers a seek only once the song is ready: late for a slow
  /// server, never for a song that fails (#1770). The player's error, or a
  /// newer command ([token]), ends the wait as well.
  ///
  /// True when a file on the target's row had failed before this seek and that
  /// ended the wait: the player still holds the failure, so the caller has to
  /// load the file (#1907).
  Future<bool> _seekPlayerToIndex(int index, {OperationToken? token}) async {
    final player = _player;
    final previous = player.currentIndex;
    if (player.processingState == ProcessingState.completed) {
      _endedSeekEcho = (index: index, transport: _transportGeneration);
    }
    // By source: a row removed before it moves the target's index.
    final target = player.sequence.elementAtOrNull(index);
    // The target's own kind: a passed-over song's successor may be current.
    final targetIsStream = _isRemoteStreamKind(
      _queueItems.elementAtOrNull(index)?.extras?['sourceKind'] as String?,
    );
    final failed = Completer<void>();
    var oldFileFailure = false;
    // The stream replays its last event and the seek repeats it (#1907): the
    // failure of a player that had already failed is that one.
    final stale =
        player.processingState == ProcessingState.idle &&
        player.playbackEvent.errorCode != null;
    final failures = player.playbackEventStream.listen((event) {
      final code = event.errorCode;
      if (code == null ||
          event.processingState != ProcessingState.idle ||
          failed.isCompleted) {
        return;
      }
      // The song being left can still fail, and a file can have failed before.
      // That only ends the wait, and the caller loads the target. A failed
      // stream is reported: its retry starts from there.
      final at = event.currentIndex;
      if (at == null ||
          !identical(player.sequence.elementAtOrNull(at), target)) {
        failed.complete();
      } else if (stale && !targetIsStream) {
        oldFileFailure = true;
        failed.complete();
      } else {
        failed.completeError(PlayerException(code, event.errorMessage, index));
      }
    }, onError: (Object _) {});
    try {
      await Future.any<void>([
        player.seek(Duration.zero, index: index),
        failed.future,
        if (token != null)
          // Quick presses still end in one native seek.
          token.cancelled.then(
            (_) => Future<void>.delayed(NavisAudioHandler._supersededSeekGrace),
          ),
      ]);
    } finally {
      unawaited(failures.cancel());
    }
    token?.checkCancelled();
    if (index != previous && player.currentIndex == previous) {
      // Any change ends the wait, not only the target: a newer skip must not
      // hold the queue lane. A quarter of the control timeout keeps the wait,
      // and the seek before it, inside that timeout.
      final changed = Completer<void>();
      final subscription = player.currentIndexStream.listen((current) {
        if (current != previous && !changed.isCompleted) changed.complete();
      });
      try {
        // Subscribed first: the stream does not replay a missed event.
        if (player.currentIndex == previous) {
          await changed.future.timeout(
            _playerControlTimeout ~/ 4,
            onTimeout: () {},
          );
        }
      } finally {
        await subscription.cancel();
      }
    }
    if (_player.processingState != ProcessingState.completed) {
      _endedSeekEcho = null;
    }
    return oldFileFailure;
  }

  /// [_seekPlayerToIndex] out of an ended queue; false when the player failed
  /// the song. A stream's recovery has started from the player's error event.
  /// A file has none: it is shown stopped, for the next Play to load it.
  Future<bool> _seekOutOfEndedQueue(int index, int transport) async {
    try {
      await _seekPlayerToIndex(index);
      return true;
    } on PlayerException {
      if (!_isRemoteStreamKind(_currentSourceKind) &&
          _isCurrentTransportIntent(transport)) {
        _supersedeTransportIntent(shouldPlay: false);
        await _player.pause();
        _broadcastPlaybackState();
        _emitSnapshot();
      }
      return false;
    }
  }

  /// Whether the player is still in that echo. Any other state, a second of
  /// progress or a newer transport command retires it, so it cannot hide the
  /// real end of the restarted song. (A desktop jump to another song can still
  /// stay `completed` until the first buffering event.)
  bool get _inEndedSeekEcho {
    final echo = _endedSeekEcho;
    if (echo == null) return false;
    final event = _player.playbackEvent;
    if (echo.transport != _transportGeneration ||
        event.processingState != ProcessingState.completed ||
        event.updatePosition >= const Duration(seconds: 1)) {
      _endedSeekEcho = null;
      return false;
    }
    return event.currentIndex == echo.index;
  }

  /// Continues a completed native playlist after an initial fill or tail
  /// release, or wraps a queue whose played head has been released.
  void _continueIntoDeferredTail() {
    if (_continuingIntoDeferredTail ||
        // An add starts its row itself; a navigation here would be a second.
        _insertStartsRow ||
        _insertStartRow != null ||
        _nextShufflePass != null ||
        _isCrossfading ||
        _radioStation != null ||
        _pendingLogicalQueueSongIds != null ||
        _isLoading ||
        _player.processingState != ProcessingState.completed ||
        _latestExplicitTransportPlaying == false ||
        _inEndedSeekEcho) {
      return;
    }
    if (_retryPrematureTranscodeEnd(_player.playbackEvent)) {
      return;
    }
    final current = _logicalCurrentIndex;
    if (current == null) return;
    final next = current + 1;
    final wrap =
        next >= _logicalQueueIds.length &&
        (_deferredHead.isNotEmpty || _shuffleEnabled) &&
        _desiredLoopMode == LoopMode.all;
    if (next >= _logicalQueueIds.length && !wrap) return;
    _continuingIntoDeferredTail = true;
    // A song that never played healthily and ends long before its duration
    // is a failed stream: advance under the automatic failover cap. One that
    // did play (an overstated duration) simply finished.
    final duration = _player.duration;
    final premature =
        !wrap &&
        duration != null &&
        _playedSinceFailover < _timeouts.healthyPlayback &&
        _player.position + _timeouts.healthyPlayback < duration;
    if (!premature) _playedSinceFailover = Duration.zero;
    unawaited(
      (premature
              ? _skipPastFailedRemoteSong(current, autoPlay: true)
              : wrap && _shuffleEnabled && _logicalQueueIds.length > 1
              ? _startNextShufflePass()
              : _selectIndex(wrap ? 0 : next))
          .whenComplete(() => _continuingIntoDeferredTail = false),
    );
  }

  /// Offers a background release when playback nears the end of the
  /// materialised queue. It runs only while the queue lane is idle and yields
  /// to every user command.
  void _maybeReleaseTail() {
    if (_disposeHandlerStarted) return;
    if (!_shouldReleaseTail()) {
      _maybeTrimPlayedSongs();
      return;
    }
    final started = _queueLane.tryRunIdle((token) async {
      if (!_shouldReleaseTail()) return;
      try {
        await _releaseTail(count: _queueWindow.page, token: token);
      } on OperationCancelledException {
        rethrow;
      } on Object catch (error, stackTrace) {
        _tailReleaseFailures++;
        final delay = Duration(
          seconds: math.min(60, 1 << math.min(6, _tailReleaseFailures)),
        );
        _tailReleaseRetryAt = DateTime.now().add(delay);
        Timer(delay, _maybeReleaseTail);
        AppLogger.warning(
          'Deferred queue release failed; retrying in ${delay.inSeconds}s. '
          '$error\n$stackTrace',
        );
      }
    });
    if (started == null) return;
    unawaited(started);
  }

  /// Moves up to [count] songs from the end of the deferred head back into
  /// the player, before the materialised queue, with one native insert (for
  /// Previous past the first song the player holds, or a near jump back).
  /// Permanently unavailable songs are dropped. Temporarily unavailable
  /// songs stay deferred with earlier history; only the suffix after them is
  /// released. A failed insert puts the songs back in the head.
  Future<void> _releaseHead({required int count, OperationToken? token}) async {
    if (_deferredHead.isEmpty || count <= 0) return;
    final take = count < _deferredHead.length ? count : _deferredHead.length;
    final start = _deferredHead.length - take;
    final entries = _deferredHead.sublist(start);
    final rows = await _rowsForDeferredEntries(entries);
    var retryThrough = -1;
    final (:prepared, :offsets) = await _prepareRowsConcurrently(
      rows,
      token: token,
      onRetryLater: (index) => retryThrough = math.max(retryThrough, index),
    );
    token?.checkCancelled();
    final releaseFrom = retryThrough + 1;
    if (releaseFrom == entries.length) {
      throw const PlaybackSourceTemporarilyUnavailableException(
        'Played songs are not playable right now.',
      );
    }
    final released = <_PreparedQueueItem>[
      for (var i = releaseFrom; i < entries.length; i++)
        if (offsets[i] case final offset?) prepared[offset],
    ];
    // Out of the head first: a timed-out insert reloads the materialised
    // queue, which must not list these songs twice.
    _deferredHead.removeRange(start + releaseFrom, _deferredHead.length);
    var inserted = const <_PreparedQueueItem>[];
    if (released.isNotEmpty) {
      try {
        inserted = await _applyMaterialisedInsert(
          released,
          at: 0,
          operation: 'release played songs',
        );
      } on Object {
        _deferredHead.addAll(entries.skip(releaseFrom));
        rethrow;
      }
    }
    final insertedIds = <_PreparedQueueItem>{...inserted};
    _reportDroppedSongs(<String>[
      for (var i = releaseFrom; i < entries.length; i++)
        if (offsets[i] == null || !insertedIds.contains(prepared[offsets[i]!]))
          entries[i].id,
    ], QueueDropReason.release);
    _afterQueueEdit(context: 'release played songs');
  }

  /// Moves played songs beyond [NavisQueueWindow.behind] out of the player
  /// into the deferred head, with one native range removal, once more than
  /// [NavisQueueWindow.trimSlack] have piled up. Idle work.
  Future<void> _trimPlayedSongs({OperationToken? token}) async {
    final current = _player.currentIndex;
    if (current == null || !_shouldTrimPlayedSongs()) return;
    final count = current - _queueWindow.behind;
    final moved = _queueItems.sublist(0, count);
    // Dart first, so a timed-out removal reloads the trimmed queue.
    _queueItems.removeRange(0, count);
    _deferredHead.addAll(moved.map(_deferredEntryForItem));
    await _removeQueueSourceRange(
      0,
      count,
      generation: _activeLoadGeneration,
      operation: 'trim played songs',
      cancelAfterSuccess: false,
    );
    token?.checkCancelled();
    await _syncNativeLoopMode();
    _afterQueueEdit(context: 'trim played songs');
  }

  void _maybeTrimPlayedSongs() {
    if (_disposeHandlerStarted || !_shouldTrimPlayedSongs()) return;
    final started = _queueLane.tryRunIdle((token) async {
      if (!_shouldTrimPlayedSongs()) return;
      try {
        await _trimPlayedSongs(token: token);
      } on OperationCancelledException {
        rethrow;
      } on Object catch (error, stackTrace) {
        AppLogger.warning('Trimming played songs failed. $error\n$stackTrace');
      }
    });
    if (started == null) return;
    unawaited(started);
  }

  bool _shouldTrimPlayedSongs() {
    if (_prematureTranscodeDeparture != null ||
        _playerMayBeStarting ||
        _radioStation != null ||
        _pendingLogicalQueueSongIds != null ||
        _isLoading ||
        _isCrossfading ||
        _crossfadeHandoffInProgress) {
      return false;
    }
    final current = _player.currentIndex;
    // Only long queues (like any that deferred songs); a short queue stays
    // whole in the player.
    return current != null &&
        current < _queueItems.length &&
        current > _queueWindow.behind + _queueWindow.trimSlack &&
        _shouldDeferTail(
          _deferredHead.length + _queueItems.length + _deferredTail.length,
        ) &&
        _sequenceMatchesQueue(_player);
  }

  Future<List<SongsTableData?>> _rowsForDeferredEntries(
    List<_DeferredQueueEntry> entries,
  ) async {
    // By canonical id: a song remapped to its canonical row may still wait
    // here under its old id until the queue catches up with the alias.
    final missing = <String>[
      for (final entry in entries)
        if (entry.song == null) _canonicalSongId(entry.id),
    ];
    final byId = <String, SongsTableData>{
      if (missing.isNotEmpty)
        for (final song in await _libraryDao.getSongsByIds(missing))
          song.id: song,
    };
    return <SongsTableData?>[
      for (final entry in entries)
        entry.song ?? byId[_canonicalSongId(entry.id)],
    ];
  }

  /// Finds [songId] in the logical queue, preferring [expected] and then the
  /// nearest other occurrence. Returns -1 when the song is no longer queued.
  int _locateQueueTarget(String songId, int expected) {
    final ids = _logicalQueueIds;
    if (expected >= 0 && expected < ids.length && ids[expected] == songId) {
      return expected;
    }
    for (var distance = 1; distance < ids.length; distance++) {
      final before = expected - distance;
      final after = expected + distance;
      if (before < 0 && after >= ids.length) break;
      if (before >= 0 && before < ids.length && ids[before] == songId) {
        return before;
      }
      if (after >= 0 && after < ids.length && ids[after] == songId) {
        return after;
      }
    }
    return -1;
  }
}
