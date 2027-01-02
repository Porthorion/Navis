part of 'navis_audio_handler.dart';

extension _NavisQueueWindow on NavisAudioHandler {
  /// Every queued song id in play order: the materialised queue followed by
  /// the deferred tail, or the requested order until a replacement is listed.
  /// Cached per revision so playback events do not rebuild it.
  List<String> get _logicalQueueIds {
    return _pendingLogicalQueueSongIds ?? _listedQueueIds;
  }

  /// The listed queue's songs, whatever is pending: what is saved.
  List<String> get _listedQueueIds {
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

  /// Whether any queue is listed. Songs the player does not hold count too.
  bool get _hasQueue =>
      _queueItems.isNotEmpty ||
      _deferredHead.isNotEmpty ||
      _deferredTail.isNotEmpty;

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

  /// The restored, unplayed queue's row while nothing is coming over it.
  int? get _restoredRow => _incoming == null ? _restoredQueueIndex : null;

  bool get _shownShuffle => _incoming?.modes?.shuffled ?? _shuffleEnabled;
  LoopMode get _shownRepeat => _incoming?.modes?.repeat ?? _desiredLoopMode;

  /// The media session's row in the published (materialised) queue.
  int? get _publishedQueueIndex {
    // The player may still have to stop: its row is not in the empty queue.
    if (_clearedEmpty) return null;
    if (_unlandedRow case final row?) {
      final at = row - _deferredHead.length;
      return at < 0 ? null : at;
    }
    return _restoredRow ?? _player.currentIndex;
  }

  /// The listed queue's own current row, also while another is coming.
  int? get _listedIndex {
    if (_restoredQueueIndex != null) {
      return _logicalIndexOf(_restoredQueueIndex);
    }
    if (_unlandedRow case final row?) return row;
    final incoming = _incoming;
    if (incoming == null) return _logicalCurrentIndex;
    return _sequenceMatchesQueue(_player)
        ? _logicalIndexOf(_player.currentIndex)
        : incoming.over.row;
  }

  Duration get _listedPosition {
    if (_restoredQueueIndex != null) return _restoredQueuePosition;
    final incoming = _incoming;
    if (incoming != null && !_sequenceMatchesQueue(_player)) {
      return incoming.over.position;
    }
    return _transportPosition;
  }

  /// The listed queue's place, as a selection takes over what is shown. A
  /// player that does not hold the queue (an output switch is reloading it)
  /// leaves only the position last shown.
  _QueuePlace get _listedPlace => (
    row: _listedIndex,
    position:
        _incoming != null ||
            _restoredQueueIndex != null ||
            _unlandedRow != null ||
            _sequenceMatchesQueue(_player)
        ? _listedPosition
        // While something loads, what is shown may belong to another row.
        : _isLoading
        ? Duration.zero
        : _snapshot.position,
  );

  /// A new queue takes its shuffle mode from the action that started it:
  /// entity Shuffle supplies its play order with the pre-shuffle ranks
  /// ([originalOrder], never shuffled twice) and turns shuffle on; every other
  /// start (Play, a song tap, search, radio, mixes, links) plays in order with
  /// shuffle off. `inPlayOrder` reloads of the current queue (failure
  /// recovery) keep the mode and order they have. The shuffle toggle still
  /// acts on the current queue afterwards. Repeat follows the same rule:
  /// "When the queue ends" picks Repeat All (start again from the top) or
  /// Repeat Off (stop) for every new queue, so a per-queue Repeat One or Off
  /// never carries over.
  _QueueModes _newQueueModes(List<String>? originalOrder) => (
    shuffled: originalOrder != null,
    originalOrder: originalOrder,
    repeat: _newQueueLoopMode,
  );

  void _setQueueModes(_QueueModes modes) {
    _shuffleEnabled = modes.shuffled;
    _originalOrder = modes.originalOrder;
    _desiredLoopMode = modes.repeat;
  }

  /// The one place a whole queue replaces the listed one. The incoming queue
  /// becomes the listed one here, with its modes, and is saved from here on.
  /// Without [takesIncoming] these are not its songs (the listed queue put
  /// back, or an overtaken load): it stays coming. [restoredAt] is the saved
  /// place of a restored queue that is being loaded.
  void _listQueue({
    bool takesIncoming = true,
    required List<MediaItem> items,
    int start = 0,
    List<_DeferredQueueEntry> head = const [],
    List<_DeferredQueueEntry> tail = const [],
    Duration? restoredAt,
  }) {
    final incoming = takesIncoming ? _incoming : null;
    if (takesIncoming) _incoming = null;
    _restoredQueueIndex = null;
    if (incoming != null || _unlandedRow != null || restoredAt != null) {
      _unlandedRow = head.length + start;
    }
    _restoredQueuePosition = restoredAt ?? Duration.zero;
    if (incoming?.modes case final modes?) {
      _setQueueModes(modes);
      _incomingModeListings++;
    }
    _queueItems
      ..clear()
      ..addAll(items);
    _deferredHead
      ..clear()
      ..addAll(head);
    _deferredTail
      ..clear()
      ..addAll(tail);
    _clearPendingLogicalQueue();
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    if (incoming != null) {
      _scheduleQueueItemsPersistence(context: 'queue listed');
    }
  }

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

  void _resyncLoopMode(String context) => unawaited(
    _syncNativeLoopMode().catchError((Object error) {
      AppLogger.debug('Repeat mode sync after "$context" failed: $error');
    }),
  );

  /// Native Repeat All requires a complete, unshuffled queue. Navis owns
  /// shuffled passes and wraps across deferred songs itself.
  Future<void> _syncNativeLoopMode() async {
    final native =
        _desiredLoopMode == LoopMode.all &&
            ((_shuffleEnabled && _logicalQueueIds.length > 1) ||
                _pendingLogicalQueueSongIds != null ||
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
    if (_queueUnheld || _queueEndedLongAgo) return false;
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
    if (_tailReleaseBackedOff) return false;
    final current = _player.currentIndex ?? 0;
    return _queueItems.length - 1 - current < _queueWindow.lowWater;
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
        // Nothing further could play a moment ago; a release tries again.
        _queueFinished && _tailReleaseBackedOff ||
        _queueEndedLongAgo ||
        _latestExplicitTransportPlaying == false ||
        // Another app took the sound; without an end, for good.
        _interruptedTransportGeneration == _transportGeneration ||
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
              : _selectIndex(wrap ? 0 : next, passOver: 1, natural: true))
          .whenComplete(() => _continuingIntoDeferredTail = false),
    );
  }

  /// An ended queue waits for its offline songs as long as a station waits for
  /// the network, not until it starts by itself hours later.
  bool get _queueEndedLongAgo =>
      _queueFinishedAt != null &&
      DateTime.now().difference(_queueFinishedAt!) > _timeouts.radioRecovery;

  bool get _tailReleaseBackedOff =>
      _tailReleaseRetryAt?.isAfter(DateTime.now()) ?? false;

  /// Tries a release again later, and later still after each failure.
  Duration _backOffTailRelease() {
    _tailReleaseFailures++;
    final delay = Duration(
      seconds: math.min(60, 1 << math.min(6, _tailReleaseFailures)),
    );
    _tailReleaseRetryAt = DateTime.now().add(delay);
    Timer(delay, _maybeReleaseTail);
    return delay;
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
        // The queue may have ended before these songs.
        _continueIntoDeferredTail();
      } on OperationCancelledException {
        rethrow;
      } on Object catch (error, stackTrace) {
        final delay = _backOffTailRelease();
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
  /// released. A song leaves the head only in the step that lists it.
  Future<void> _releaseHead({required int count, OperationToken? token}) async {
    if (_deferredHead.isEmpty || count <= 0) return;
    final take = count < _deferredHead.length ? count : _deferredHead.length;
    final start = _deferredHead.length - take;
    final entries = _deferredHead.sublist(start);
    final headRevision = _deferredHead.structureRevision;
    final rows = await _rowsForDeferredEntries(entries);
    var retryThrough = -1;
    final (:prepared, :offsets) = await _prepareRowsConcurrently(
      rows,
      token: token,
      onRetryLater: (index) => retryThrough = math.max(retryThrough, index),
    );
    token?.checkCancelled();
    // Clear queue, or a restore outside the lane: nothing of these returns.
    if (_deferredHead.structureRevision != headRevision) {
      throw OperationCancelledException();
    }
    final releaseFrom = retryThrough + 1;
    if (releaseFrom == entries.length) {
      throw const PlaybackSourceTemporarilyUnavailableException(
        'Played songs are not playable right now.',
      );
    }
    // The entry of each released song.
    final releasedAt = <int>[
      for (var i = releaseFrom; i < entries.length; i++)
        if (offsets[i] != null) i,
    ];
    final released = <_PreparedQueueItem>[
      for (final i in releasedAt) prepared[offsets[i]!],
    ];
    // Out of the head in the step that lists them: saves made during the
    // insert, and a timed-out one, find the whole queue.
    void leaveHead(int from) =>
        _deferredHead.removeRange(start + from, _deferredHead.length);

    var inserted = const <_PreparedQueueItem>[];
    if (released.isNotEmpty) {
      _anchorPlayingRow((row) => row + released.length, steps: true);
      inserted = await _applyMaterialisedInsert(
        released,
        at: 0,
        operation: 'release played songs',
        // The first one takes the unavailable songs before it along.
        onListed: (i) => leaveHead(i == 0 ? releaseFrom : releasedAt[i]),
      );
    } else {
      leaveHead(releaseFrom);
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
    _anchorPlayingRow((row) => row - count, steps: true);
    // Dart first, so a timed-out removal reloads the trimmed queue.
    _queueItems.removeRange(0, count);
    _deferredHead.addAll(moved.map(_deferredEntryForItem));
    await _removeQueueSourceRange(
      0,
      count,
      generation: _activeLoadGeneration,
      operation: 'trim played songs',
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
        _crossfadeHandoffInProgress ||
        // The player's index is still the one from before the last edit.
        _reorderMetadataAnchor != null) {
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
        );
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

  /// A relink deletes the row under the old id, so a row read before it is
  /// read again under the library's, as for [_rowsForDeferredEntries]. A row
  /// the library still has, and a remote copy, keep what they were queued
  /// with. [askDatabase] also follows renames the player has not been told of
  /// yet. When the library cannot be read the rows stay as they are.
  Future<List<SongsTableData>> _relinkedRows(
    List<SongsTableData> rows, {
    bool askDatabase = false,
  }) async {
    try {
      final stored = askDatabase
          ? await _libraryDao.attachedDatabase.songIdentityDao.getAliasesFor([
              for (final row in rows) row.id,
            ])
          : const <String, String>{};
      return await _rowsAfterRelink(rows, stored);
    } on Object catch (error, stackTrace) {
      AppLogger.warning('Relinked rows not read. $error\n$stackTrace');
      return rows;
    }
  }

  Future<List<SongsTableData>> _rowsAfterRelink(
    List<SongsTableData> rows,
    Map<String, String> stored,
  ) async {
    String target(SongsTableData row) =>
        stored[row.id] ?? _canonicalSongId(row.id);
    bool renamed(SongsTableData row) =>
        !row.isExternal && target(row) != row.id;
    final ids = [
      for (final row in rows.where(renamed)) ...[row.id, target(row)],
    ];
    if (ids.isEmpty) return rows;
    final byId = <String, SongsTableData>{
      for (final song in await _libraryDao.getSongsByIds(ids)) song.id: song,
    };
    return [
      for (final row in rows)
        renamed(row) && !byId.containsKey(row.id)
            ? byId[target(row)] ?? row
            : row,
    ];
  }

  /// The first of [rows] whose song in [songs] can play now, null when none
  /// can. [check] throws once the search is no longer wanted.
  Future<int?> _firstPlayable(
    List<SongsTableData?> songs,
    Iterable<int> rows,
    void Function() check,
  ) async {
    Future<bool> playable(SongsTableData? song) async {
      if (song == null) return false;
      try {
        await _sourceResolver.resolveForSong(song);
        return true;
      } on Object {
        return false;
      }
    }

    // The first one nearly always can.
    var size = 1;
    for (var left = rows; left.isNotEmpty; left = left.skip(size), size = 64) {
      final batch = left.take(size).toList();
      final found = (await Future.wait([
        for (final row in batch) playable(songs[row]),
      ])).indexOf(true);
      check();
      if (found >= 0) return batch[found];
    }
    return null;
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
