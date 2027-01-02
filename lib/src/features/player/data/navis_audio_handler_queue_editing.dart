part of 'navis_audio_handler.dart';

extension _NavisQueueEditing on NavisAudioHandler {
  /// Appends [entries] to the end of the logical queue without interrupting
  /// playback. Behind a deferred tail they simply join it; otherwise up to one
  /// page is materialised with a single native append and the rest deferred.
  /// Returns the ids that were dropped as unplayable.
  Future<List<String>> _appendToQueue(
    List<_DeferredQueueEntry> entries, {
    required OperationToken token,
    required String context,
    required int userIntent,
  }) async {
    if (entries.isEmpty) return const <String>[];
    if (_deferredTail.isNotEmpty) {
      _deferredTail.addAll(entries);
      _afterQueueEdit(context: context);
      return const <String>[];
    }
    final materialize = entries.length > _queueWindow.page
        ? entries.sublist(0, _queueWindow.page)
        : entries;
    final rows = await _rowsForDeferredEntries(materialize);
    final (:prepared, :offsets) = await _prepareRowsConcurrently(
      rows,
      token: token,
    );
    final skipped = <String>[
      for (var i = 0; i < materialize.length; i++)
        if (offsets[i] == null) materialize[i].id,
    ];
    var inserted = const <_PreparedQueueItem>[];
    final wasPlayingBeforeMutation = _player.playing;
    final firstInsertedIndex = _queueItems.length;
    final queueWasCompletedBeforeInsertion =
        _player.processingState == ProcessingState.completed;
    _insertStartsRow = wasPlayingBeforeMutation && prepared.isNotEmpty;
    if (prepared.isNotEmpty) {
      inserted = await _applyMaterialisedInsert(
        prepared,
        at: _queueItems.length,
        operation: '$context append',
      );
      skipped.addAll(
        prepared
            .where((item) => !inserted.contains(item))
            .map((item) => item.song.id),
      );
    }
    if (materialize.length < entries.length) {
      _deferredTail.addAll(entries.sublist(materialize.length));
      await _syncNativeLoopMode();
    }
    // Last: the start must find every row listed.
    if (prepared.isNotEmpty) {
      _resumeInsertedItemIfCompleted(
        wasPlayingBeforeMutation: wasPlayingBeforeMutation,
        queueWasCompletedBeforeInsertion: queueWasCompletedBeforeInsertion,
        firstInsertedIndex: firstInsertedIndex,
        userIntent: userIntent,
      );
    }
    if (inserted.isEmpty && materialize.length == entries.length) {
      return skipped;
    }
    _afterQueueEdit(context: context);
    return skipped;
  }

  /// Inserts prepared songs at materialised index [at] with one native call
  /// (and one mirror call on an in-sync crossfade deck). A successful native
  /// call is always committed. When the batch fails, songs are inserted one by
  /// one and the failing ones skipped. Returns the songs that were inserted.
  Future<List<_PreparedQueueItem>> _applyMaterialisedInsert(
    List<_PreparedQueueItem> prepared, {
    required int at,
    required String operation,
    // The repair mirrors its twin itself, after the Dart queue is final.
    bool mirrorDeck = true,
    // Returns once the index event of the insert has arrived (#1898).
    bool awaitIndex = false,
  }) async {
    // A player that lost the queue (#1774) takes nothing: each song it refuses
    // below would leave the queue as a bad one. Nothing leaves the deferred
    // lists either.
    if (!_sequenceMatchesQueue(_player)) {
      prepared.forEach(_disposeUnattached);
      if (_reorderMetadataAnchor != null) _anchorPlayingRow((row) => row);
      throw StateError('The player does not hold the queue.');
    }
    final inactiveDeck = _crossfadePlayer;
    final deckInSync =
        inactiveDeck != null &&
        inactiveDeck.sequence.length == _queueItems.length;
    // The sources were built before they had a place: stamp them with the
    // levels the queue after this insert gives them.
    if (replayGainInPipeline) {
      _stampReplayGainFor(prepared, [
        for (final queued in _queueItems.take(at))
          queued.extras?['albumId'] as String?,
        for (final item in prepared)
          item.mediaItem.extras?['albumId'] as String?,
        for (final queued in _queueItems.skip(at))
          queued.extras?['albumId'] as String?,
      ], at: at);
    }
    Future<void> apply(int index, List<_PreparedQueueItem> items) {
      final sources = items
          .map((item) => item.audioSource)
          .toList(growable: false);
      return _runTimedPlayerOperation(
        generation: _activeLoadGeneration,
        operation: operation,
        action: () async {
          await (index >= _queueItems.length
              ? _player.addAudioSources(sources)
              : _player.insertAudioSources(index, sources));
          if (awaitIndex) await _editIndexArrives();
        },
        songId: items.first.song.id,
        cancelAfterSuccess: false,
        reloadQueueOnTimeout: true,
      );
    }

    final inserted = <_PreparedQueueItem>[];
    try {
      await apply(at, prepared);
      _queueItems.insertAll(at, prepared.map((item) => item.mediaItem));
      inserted.addAll(prepared);
    } on PlaybackLoadTimeoutException {
      rethrow;
    } on OperationCancelledException {
      rethrow;
    } on Object catch (error) {
      AppLogger.warning(
        '$operation failed for ${prepared.length} songs; inserting them one '
        'by one. $error',
      );
      var index = at;
      for (final item in prepared) {
        try {
          await apply(index, <_PreparedQueueItem>[item]);
        } on PlaybackLoadTimeoutException {
          rethrow;
        } on Object {
          _lastFailedSongId = item.song.id;
          continue;
        }
        _queueItems.insert(index, item.mediaItem);
        inserted.add(item);
        index++;
      }
    }
    // Register before the (bounded) deck mirror: the native insert is final.
    _observeLockCacheForPrepared(inserted);
    if (deckInSync && mirrorDeck && inserted.isNotEmpty) {
      await _mirrorInsertOnDeck(
        inactiveDeck,
        inserted,
        at: at,
        operation: operation,
      );
    }
    return inserted;
  }

  /// Mirrors an insert on the inactive crossfade deck, bounded like every
  /// other mirrored edit so a hung deck cannot hold the queue lane. Returns
  /// whether the deck took it.
  Future<bool> _mirrorInsertOnDeck(
    AudioPlayer deck,
    List<_PreparedQueueItem> inserted, {
    required int at,
    required String operation,
  }) async {
    final writers = _heldLockCacheWriters();
    final clones = inserted
        .map((item) => _inactiveDeckSource(item, writers))
        .toList(growable: false);
    try {
      await _runTimedPlayerOperation(
        generation: _activeLoadGeneration,
        operation: '$operation inactive',
        action: () => at >= deck.sequence.length
            ? deck.addAudioSources(clones)
            : deck.insertAudioSources(at, clones),
        songId: inserted.first.song.id,
        timeout: _playerResetTimeout,
        cancelAfterSuccess: false,
        reloadQueueOnTimeout: true,
      );
      return true;
    } on Object catch (error) {
      AppLogger.debug('$operation inactive deck mirror failed: $error');
      return false;
    }
  }

  /// Publishes a queue edit: one queue emission, one coalesced save, one
  /// snapshot.
  void _afterQueueEdit({required String context}) {
    final seek = _pendingSeek;
    if (seek != null &&
        _resolveCurrentQueueMetadata().mediaItem?.id == seek.songId) {
      seek.queueIndex = _logicalCurrentIndex;
    }
    // An edit may have emptied the deferred tail, which re-enables repeat-all.
    unawaited(
      _syncNativeLoopMode().catchError((Object error) {
        AppLogger.debug('Repeat mode sync after "$context" failed: $error');
      }),
    );
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _syncSidecarChain();
    // An index event emitted during the native edit may have been deferred
    // until this mirror committed. Refresh its song-scoped state now.
    if (!_isLoading && _pendingLogicalQueueSongIds == null) {
      final resolved = _resolveCurrentQueueMetadata();
      _updateScrobbleSession(
        resolved.mediaItem,
        currentIndex: resolved.currentIndex,
      );
      _applyReplayGainVolume();
    }
    _scheduleQueueItemsPersistence(context: context);
    _broadcastPlaybackState();
    _emitSnapshot();
  }

  /// Runs a queue edit in order behind other queue work. An edit that finds
  /// a replacement still loading (its owner was superseded by a navigation
  /// queued after this edit) waits for that once, so it applies to the
  /// finished queue rather than the half-built one. Waiting means going to
  /// the back of the lane, so later edits that reach the front first go
  /// back too: edits always apply in the order they were made.
  Future<void> _enqueueQueueEdit(
    Future<void> Function(OperationToken token) edit, {
    bool prepareSources = true,
  }) {
    final done = Completer<void>();
    final sequence = ++_queueEditSequence;
    var waitedForLoad = false;
    Future<void> attempt() async {
      var requeue = false;
      OperationToken? ran;
      try {
        await _queueLane.enqueue((token) async {
          await _ready;
          if (prepareSources) await _prepareRestoredQueueInLane(token);
          // A replacement cancelled this edit while it waited above; attempt()
          // already settled it, so requeueing would leak its sequence.
          if (token.isCancelled) return;
          final behindWaitingEdit = _requeuedQueueEdits.any(
            (earlier) => earlier < sequence,
          );
          if (behindWaitingEdit ||
              (!waitedForLoad && _pendingLogicalQueueSongIds != null)) {
            if (!behindWaitingEdit) waitedForLoad = true;
            _requeuedQueueEdits.add(sequence);
            requeue = true;
            return;
          }
          ran = token;
          _invalidateTranscodeEndOccurrence();
          try {
            await edit(token);
          } finally {
            _invalidateTranscodeEndOccurrence();
            _insertStartsRow = false;
          }
        });
      } on Object catch (error, stackTrace) {
        _requeuedQueueEdits.remove(sequence);
        if (!done.isCompleted) done.completeError(error, stackTrace);
        return;
      }
      if (requeue) {
        unawaited(attempt());
        return;
      }
      _requeuedQueueEdits.remove(sequence);
      if (done.isCompleted) return;
      // A replacement discarded the edit before it ran or stopped it midway;
      // report that rather than success.
      if (ran == null || ran!.isCancelled) {
        done.completeError(OperationCancelledException());
      } else {
        done.complete();
      }
    }

    unawaited(attempt());
    return done.future;
  }

  /// Moves the materialised songs from [from] onward back to the front of
  /// the deferred tail with one native range removal.
  Future<void> _deferMaterialisedFrom(int from) async {
    final end = _queueItems.length;
    if (from >= end) return;
    final inactiveDeck = _crossfadePlayer;
    final deckInSync =
        inactiveDeck != null && inactiveDeck.sequence.length == end;
    await _runTimedPlayerOperation(
      generation: _activeLoadGeneration,
      operation: 'defer materialised queue',
      reloadQueueOnTimeout: true,
      action: () => _player.removeAudioSourceRange(from, end),
      songId: _queueItems[from].id,
      timeout: _playerResetTimeout,
      cancelAfterSuccess: false,
    );
    final moved = _queueItems.sublist(from);
    _queueItems.removeRange(from, end);
    _deferredTail.insertAll(0, moved.map(_deferredEntryForItem));
    if (deckInSync) {
      try {
        await inactiveDeck.removeAudioSourceRange(from, end);
      } on Object catch (error) {
        AppLogger.debug('Deferred range deck mirror failed: $error');
      }
    }
  }

  /// Applies a queue edit the Dart queue already reflects to the active
  /// player, and then to the inactive crossfade deck when [mirror] says it
  /// is in step. A stuck native call times out and reloads the queue into
  /// rebuilt players instead of holding the queue lane forever.
  Future<void> _timedQueueEdit(
    String operation,
    Future<void> Function(AudioPlayer player) action, {
    required String songId,
    bool Function(AudioPlayer deck)? mirror,
  }) async {
    try {
      await _runTimedPlayerOperation(
        generation: _activeLoadGeneration,
        operation: operation,
        action: () => action(_player),
        songId: songId,
        timeout: _playerResetTimeout,
        cancelAfterSuccess: false,
        reloadQueueOnTimeout: true,
      );
    } on Object {
      _reorderMetadataAnchor = null; // the edit never landed
      rethrow;
    }
    final deck = _crossfadePlayer;
    if (deck == null || !(mirror?.call(deck) ?? false)) return;
    try {
      await _runTimedPlayerOperation(
        generation: _activeLoadGeneration,
        operation: '$operation inactive',
        action: () => action(deck),
        songId: songId,
        timeout: _playerResetTimeout,
        cancelAfterSuccess: false,
        reloadQueueOnTimeout: true,
      );
    } on Object catch (error) {
      AppLogger.debug('$operation inactive deck mirror failed: $error');
    }
  }

  Future<void> _removeQueueSourceRange(
    int start,
    int end, {
    required int generation,
    required String operation,
    // False when the caller has edited the lists already: a removal that
    // landed must then count, or lists and player disagree.
    bool cancelAfterSuccess = true,
  }) async {
    await _runTimedPlayerOperation(
      generation: generation,
      operation: operation,
      action: () => _player.removeAudioSourceRange(start, end),
      songId: '$start-$end',
      timeout: _playerResetTimeout,
      cancelAfterSuccess: cancelAfterSuccess,
      reloadQueueOnTimeout: true,
    );
    final inactiveDeck = _crossfadePlayer;
    if (inactiveDeck == null) {
      return;
    }
    try {
      await _runTimedPlayerOperation(
        generation: generation,
        operation: '$operation inactive',
        action: () => inactiveDeck.removeAudioSourceRange(start, end),
        songId: '$start-$end',
        timeout: _playerResetTimeout,
        // Recovery rebuilds both decks, emptying the active one too.
        reloadQueueOnTimeout: true,
      );
    } on Object catch (error) {
      AppLogger.debug(
        '$operation inactive deck range removal failed '
        'for $start-$end: $error',
      );
    }
  }

  void _resumeInsertedItemIfCompleted({
    required bool wasPlayingBeforeMutation,
    required bool queueWasCompletedBeforeInsertion,
    required int firstInsertedIndex,
    required int userIntent,
  }) {
    final resumeIndex = navisResumeIndexAfterQueueInsertion(
      wasPlayingBeforeMutation: wasPlayingBeforeMutation,
      queueWasCompletedBeforeMutation: queueWasCompletedBeforeInsertion,
      processingStateAfterMutation: _player.processingState,
      firstInsertedIndex: firstInsertedIndex,
      queueLength: _queueItems.length,
    );
    // A tap, skip or Pause since the add was asked for owns playback now.
    // Nor is a second row started while one still is.
    if (resumeIndex == null ||
        userIntent != _userPlaybackIntent ||
        _insertStartRow != null ||
        // Sought out of the end, and the player has not said so yet.
        _inEndedSeekEcho) {
      return;
    }

    _clearQueueReplacementMetadataAnchor();
    // The player holds the rows: send it there and let go of the edit lane, as
    // at a gapless change. A stalling or failing stream is the stall watchdog's
    // and recovery's from here; a tap or skip is an ordinary navigation.
    final item = _queueItems[resumeIndex];
    final stale = _player.currentIndex;
    if (stale != null && stale != resumeIndex) {
      // The player reports the new row late: an edit made meanwhile must take
      // the started song for the current one.
      _reorderStaleIndex = stale;
      _reorderMetadataAnchor = NavisQueueReplacementMetadataAnchor(
        expectedIndex: resumeIndex,
        mediaItem: item,
      );
    }
    unawaited(_startInsertedRow(resumeIndex));
    _setCurrentMediaItem(item);
    unawaited(_playWithFocusRecovery());
  }

  Future<void> _startInsertedRow(int row) async {
    final transport = _transportGeneration;
    final seek = Object();
    _insertStart = (item: _queueItems[row], transport: transport, seek: seek);
    try {
      await _seekOutOfEndedQueue(row, transport);
    } on Object catch (error) {
      AppLogger.debug('start of an added song failed: $error');
    } finally {
      // A start after this row was removed owns the field now.
      if (identical(_insertStart?.seek, seek)) _insertStart = null;
    }
  }

  /// Where the row being started is now.
  int? get _insertStartRow {
    final start = _insertStart;
    if (start == null || !_isCurrentTransportIntent(start.transport)) {
      return null;
    }
    final row = _queueItems.indexWhere((item) => identical(item, start.item));
    return row < 0 ? null : row;
  }

  /// [removeAt] for index [index] past the deferred head.
  Future<void> _removeAtLocked(int index) async {
    {
      final total =
          _deferredHead.length + _queueItems.length + _deferredTail.length;
      if (index < 0 || index >= total - _deferredHead.length) {
        return;
      }

      if (total == 1) {
        await _clearQueueInternal(persist: true);
        return;
      }

      if (index >= _queueItems.length) {
        _deferredTail.removeAt(index - _queueItems.length);
        if (_deferredTail.isEmpty) await _syncNativeLoopMode();
        _scheduleQueueItemsPersistence(context: 'remove at');
        _broadcastPlaybackState();
        _emitSnapshot();
        return;
      }

      // The player needs a following song before its last materialised one
      // goes; otherwise removing the current song would end playback.
      if (index == _queueItems.length - 1 && _deferredTail.isNotEmpty) {
        try {
          await _releaseTail(count: _queueWindow.page);
        } on PlaybackSourceTemporarilyUnavailableException {
          // Nothing playable follows yet; the removal still applies.
        }
      }

      // Remove the audio source and queue item incrementally — this does NOT
      // interrupt playback of other items.  If the currently playing item is
      // removed, just_audio automatically advances to the next item.
      if (_logicalCurrentIndex == _deferredHead.length + index) {
        _seekLane.cancelCurrent();
        _cancelPendingSeek();
      }
      _anchorPlayingRow((row) => _rowAfterMove(row, index, null));
      final removed = _queueItems.removeAt(index);
      await _timedQueueEdit(
        'remove queue item',
        (player) => player.removeAudioSourceAt(index),
        songId: removed.id,
        mirror: (deck) => deck.sequence.length > index,
      );

      // Update the mediaItem stream to match whatever is now current.
      final resolved = _resolveCurrentQueueMetadata();
      final nowIndex = resolved.currentIndex;
      final nowItem = resolved.mediaItem;
      if (nowItem != null &&
          nowIndex != null &&
          nowIndex >= 0 &&
          nowIndex < _queueItems.length) {
        _setCurrentMediaItem(nowItem);
      }

      _afterQueueEdit(context: 'remove at');
    }
  }

  /// [reorderQueue] with both indices past the deferred head.
  Future<void> _reorderLocked(int oldIndex, int newIndex) async {
    {
      final total = _queueItems.length + _deferredTail.length;
      if (total == 0) {
        return;
      }
      if (oldIndex < 0 || oldIndex >= total) {
        return;
      }
      // ReorderableListView can report newIndex == length when dragging to
      // the end; treat that as a valid destination.
      if (newIndex < 0 || newIndex > total) {
        return;
      }

      final adjustedIndex = oldIndex < newIndex
          ? newIndex - 1
          : newIndex.clamp(0, total - 1);
      if (oldIndex == adjustedIndex) {
        return;
      }

      var materialized = _queueItems.length;
      if (oldIndex >= materialized && adjustedIndex >= materialized) {
        // Both ends deferred: a Dart-only move.
        final entry = _deferredTail.removeAt(oldIndex - materialized);
        _deferredTail.insert(adjustedIndex - materialized, entry);
      } else if (oldIndex >= materialized) {
        // Deferred song moved into the player's window: resolve it and insert
        // it with one native call.
        final entry = _deferredTail.removeAt(oldIndex - materialized);
        final List<_PreparedQueueItem> inserted;
        try {
          final rows = await _rowsForDeferredEntries(<_DeferredQueueEntry>[
            entry,
          ]);
          final (:prepared, offsets: _) = await _prepareRowsConcurrently(rows);
          _anchorPlayingRow(
            (row) => prepared.isEmpty || adjustedIndex > row ? null : row + 1,
          );
          inserted = prepared.isEmpty
              ? const <_PreparedQueueItem>[]
              : await _applyMaterialisedInsert(
                  prepared,
                  at: adjustedIndex,
                  operation: 'reorder into window',
                );
        } on Object {
          // Keep the song queued where it was.
          _deferredTail.insert(oldIndex - materialized, entry);
          rethrow;
        }
        if (inserted.isEmpty) {
          _tailDroppedSongCount++;
          _reportDroppedSongs(<String>[entry.id], QueueDropReason.insert);
        }
      } else {
        if (adjustedIndex >= materialized &&
            oldIndex == (_player.currentIndex ?? -1)) {
          // Keep the playing song in the player: release through the target
          // so the move stays inside the window.
          try {
            await _releaseTail(count: adjustedIndex - materialized + 1);
          } on PlaybackSourceTemporarilyUnavailableException {
            // The target stays deferred; the move below handles that.
          }
          materialized = _queueItems.length;
        }
        if (adjustedIndex < materialized) {
          _anchorPlayingRow(
            (row) => _rowAfterMove(row, oldIndex, adjustedIndex),
          );
          // Reorder the in-memory queue items to match the new order.
          final movedItem = _queueItems.removeAt(oldIndex);
          _queueItems.insert(adjustedIndex, movedItem);

          // Move the audio source in the player's playlist — this does NOT
          // interrupt playback; just_audio tracks the current item internally.
          _nativeMoveCount++;
          await _timedQueueEdit(
            'reorder queue',
            (player) => player.moveAudioSource(oldIndex, adjustedIndex),
            songId: movedItem.id,
            mirror: (deck) =>
                deck.sequence.length > oldIndex &&
                deck.sequence.length > adjustedIndex,
          );
        } else {
          // Materialised song moved behind the window: take it out of the
          // player and defer it at its new logical position.
          _anchorPlayingRow((row) => _rowAfterMove(row, oldIndex, null));
          // Deferred before the native call, so a timeout cannot lose it.
          final movedItem = _queueItems.removeAt(oldIndex);
          _deferredTail.insert(
            adjustedIndex - _queueItems.length,
            _deferredEntryForItem(movedItem),
          );
          await _timedQueueEdit(
            'reorder behind window',
            (player) => player.removeAudioSourceAt(oldIndex),
            songId: movedItem.id,
            mirror: (deck) => deck.sequence.length > oldIndex,
          );
        }
      }

      // Reorders arrive in bursts (drag sequences), and each full-queue write
      // rewrites every row. Persist once the burst settles.
      _afterQueueEdit(context: 'reorder queue');
    }
  }

  bool _entryHasOffset(int index) {
    final source = _player.sequence.elementAtOrNull(index);
    return (source != null && source.positionOffset > Duration.zero) ||
        _positionOffsetOf(_queueItems.elementAtOrNull(index)) > Duration.zero;
  }

  /// Whether the entry at [index] streams a song whose sidecar file finished
  /// (#685). Not while a fade runs: the deck plays the target entry.
  bool _entryHasCompletedSidecar(int index) {
    final item = _queueItems.elementAtOrNull(index);
    return item != null &&
        !_isCrossfading &&
        index != _crossfadeTargetIndex &&
        _fileSwapPending.contains(item.id) &&
        item.extras?['sourceKind'] == PlaybackSourceKind.directStream.name;
  }

  bool _entryNeedsRepair(int index) =>
      _entryHasOffset(index) || _entryHasCompletedSidecar(index);

  /// A song left mid-way as an offset (transcode) stream still holds its
  /// offset and would start there when played again. Replaces every such
  /// non-current entry with a fresh, offset-free source, as an ordinary queue
  /// edit: it keeps FIFO order with user edits and a navigation queued
  /// later lands after it. Never touches the current song.
  void _repairDepartedOffsetEntries() {
    final current = _player.currentIndex;
    if (_disposeHandlerStarted ||
        !List<int>.generate(
          _queueItems.length,
          (i) => i,
        ).any((i) => i != current && _entryNeedsRepair(i))) {
      return;
    }
    // One repair covers every stale entry, including songs left while it
    // runs (it rescans), so none is enqueued while another is in flight.
    if (_offsetRepairInFlight) return;
    _offsetRepairInFlight = true;
    unawaited(
      _enqueueQueueEdit(_repairOffsetEntriesLocked)
          .catchError((Object error) {
            // A superseding replacement rebuilds the queue anyway.
            AppLogger.debug('Offset entry repair skipped: $error');
          })
          .whenComplete(() => _offsetRepairInFlight = false),
    );
  }

  Future<void> _repairOffsetEntriesLocked(OperationToken token) async {
    final tried = Set<MediaItem>.identity();
    var edited = false;
    while (true) {
      final stale = <MediaItem>[
        for (var i = 0; i < _queueItems.length; i++)
          if (i != _player.currentIndex &&
              _entryNeedsRepair(i) &&
              !tried.contains(_queueItems[i]))
            _queueItems[i],
      ];
      if (stale.isEmpty) break;
      for (final item in stale) {
        tried.add(item);
        edited |= await _repairOffsetEntry(item, token);
      }
    }
    if (edited) _afterQueueEdit(context: 'offset entry repair');
  }

  /// On desktop an edit returns with its index event sent but still on its way
  /// through async streams: `currentIndex` is the old one until the next turn
  /// of the event loop (#1898). The repair reads the index between two edits
  /// and after them; every other edit holds an anchor instead.
  Future<void> _editIndexArrives() async {
    if (_isDesktopRuntime) await Future<void>.delayed(Duration.zero);
  }

  /// Replaces the queue entry [item] with a fresh source; whether it did.
  Future<bool> _repairOffsetEntry(MediaItem item, OperationToken token) async {
    token.checkCancelled();
    if (!_sequenceMatchesQueue(_player)) return false;
    final expected = _queueItems.indexWhere((entry) => identical(entry, item));
    final rows = await _rowsForDeferredEntries(<_DeferredQueueEntry>[
      _deferredEntryForItem(item),
    ]);
    final (prepared: fetched, offsets: _) = await _prepareRowsConcurrently(
      rows,
      token: token,
    );
    token.checkCancelled();
    // Nothing else edits the queue while this edit holds the lane, but an
    // earlier one may have moved, removed or reached the entry: find it
    // again by identity, with no await before the native calls. A copyWith
    // (cover cached, like) meanwhile replaced the object, not the song: take
    // the same song nearest its old place.
    var at = _queueItems.indexWhere((entry) => identical(entry, item));
    if (at < 0 && expected >= 0) {
      for (var d = 0; d < _queueItems.length && at < 0; d++) {
        for (final i in [expected - d, expected + d]) {
          if (i >= 0 &&
              i < _queueItems.length &&
              _queueItems[i].id == item.id) {
            at = i;
            break;
          }
        }
      }
    }
    // The fresh item was built from the rows read before the awaits: keep
    // what the queue learned meanwhile.
    final live = at >= 0 ? _queueItems[at] : null;
    final prepared = live == null || identical(live, item) || fetched.isEmpty
        ? fetched
        : <_PreparedQueueItem>[
            _PreparedQueueItem(
              song: fetched.first.song,
              source: fetched.first.source,
              mediaItem: fetched.first.mediaItem.copyWith(
                extras: <String, Object?>{
                  ...?fetched.first.mediaItem.extras,
                  for (final key in const ['liked', 'artCacheFile'])
                    if (live.extras?.containsKey(key) ?? false)
                      key: live.extras![key],
                },
              ),
              audioSource: fetched.first.audioSource,
            ),
            ...fetched.skip(1),
          ];
    if (at >= 0 && prepared.isNotEmpty && !_entryHasOffset(at)) {
      // A finished sidecar: only the cached file replaces the stream. Another
      // kind (quality mismatch) is dropped for good, so it cannot loop.
      if (prepared.first.source.kind != PlaybackSourceKind.file) {
        _fileSwapPending.remove(item.id);
        return false;
      }
    }
    if (prepared.isEmpty ||
        at < 0 ||
        at == _player.currentIndex ||
        (_isCrossfading && at == _crossfadeTargetIndex) ||
        !_sequenceMatchesQueue(_player)) {
      return false;
    }
    // Insert the fresh source behind the old one, then drop the old one:
    // the entry is never missing and the current song is never touched.
    // The deck is mirrored last, so the Dart queue never holds both entries
    // across an await (a tap or navigation would resolve against the twin).
    final deck = _crossfadePlayer;
    final deckInSync =
        deck != null && deck.sequence.length == _queueItems.length;
    final player = _player;
    final playing = player.currentIndex;
    final inserted = await _applyMaterialisedInsert(
      prepared,
      at: at + 1,
      operation: 'repair offset entry',
      mirrorDeck: false,
      awaitIndex: true,
    );
    if (inserted.isEmpty) return false;
    if (!identical(_player, player)) {
      // A crossfade handed off during the insert: the twin sits on the deck
      // that just went idle, and the current one is not touched (#692).
      _queueItems.removeAt(at + 1);
      await _runTimedPlayerOperation(
        generation: _activeLoadGeneration,
        operation: 'remove queue item inactive',
        action: () => player.removeAudioSourceAt(at + 1),
        songId: item.id,
        timeout: _playerResetTimeout,
        cancelAfterSuccess: false,
        reloadQueueOnTimeout: true,
      );
      return false;
    }
    // The player may have advanced onto the old entry while the twin was
    // inserted: keep that source and drop the twin; the discontinuity reopen
    // restarts it from 0.
    // A crossfade may also have started onto the entry during the insert: the
    // deck plays it, so the deck is left alone and the twin is dropped.
    final becameCurrent =
        _player.currentIndex == at ||
        (_isCrossfading && at == _crossfadeTargetIndex);
    final dropAt = becameCurrent ? at + 1 : at;
    if (becameCurrent) {
      AppLogger.debug(
        'Offset repair rolled back: ${item.id} became current or a fade '
        'target.',
      );
    }
    // A removal in front of the playing row: the index follows it late (#1851).
    // Past the old row, the index has followed the insert, maybe with the song
    // ending on top. At or before it, it is late or went back: not pinned.
    final pins =
        playing != null && playing > at && (player.currentIndex ?? 0) > playing;
    if (pins) {
      _anchorPlayingRow((row) => _rowAfterMove(row, dropAt, null));
    }
    final removed = _queueItems.removeAt(dropAt);
    _rowSwapInFlight = true;
    try {
      await _timedQueueEdit('remove queue item', (player) async {
        await player.removeAudioSourceAt(dropAt);
        await _editIndexArrives();
      }, songId: removed.id);
    } finally {
      _rowSwapInFlight = false;
    }
    if (pins) _releaseSwapPin(); // another edit's pin stays
    if (deckInSync && !becameCurrent) {
      final mirrored = await _mirrorInsertOnDeck(
        deck,
        inserted,
        at: at + 1,
        operation: 'repair offset entry',
      );
      if (mirrored) {
        try {
          await _runTimedPlayerOperation(
            generation: _activeLoadGeneration,
            operation: 'remove queue item inactive',
            action: () => deck.removeAudioSourceAt(at),
            songId: removed.id,
            timeout: _playerResetTimeout,
            cancelAfterSuccess: false,
            reloadQueueOnTimeout: true,
          );
        } on Object catch (error) {
          AppLogger.debug('Offset repair deck removal failed: $error');
        }
      }
    }
    if (!becameCurrent) _fileSwapPending.remove(removed.id);
    return !becameCurrent;
  }

  MediaItem _withCanonicalId(MediaItem item) {
    final canonicalId = _canonicalSongId(item.id);
    return canonicalId == item.id ? item : item.copyWith(id: canonicalId);
  }

  /// Rewrites queued songs to their canonical ids after an alias update.
  void _remapQueueToCanonicalIds() {
    _renameQueueToCanonicalIds();
    if (_currentMediaItem != null) {
      _setCurrentMediaItem(_withCanonicalId(_currentMediaItem!));
    }
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _emitSnapshot();
    _scheduleQueueItemsPersistence(context: 'song identity alias update');
  }

  /// The renaming alone: nothing is published or saved.
  void _renameQueueToCanonicalIds() {
    for (var index = 0; index < _queueItems.length; index++) {
      _replaceQueueItem(index, _withCanonicalId(_queueItems[index]));
    }
    // Deferred entries too, head and tail, even when they carry a remote row:
    // a retired id would fail every queue save (the row is gone). A canonical
    // song is a library row, so the entry is re-read by its id when loaded.
    for (final deferred in [_deferredHead, _deferredTail]) {
      for (var index = 0; index < deferred.length; index++) {
        final canonicalId = _canonicalSongId(deferred[index].id);
        if (canonicalId != deferred[index].id) {
          deferred.replaceAt(index, _DeferredQueueEntry(canonicalId));
        }
      }
    }
    final original = _originalOrder;
    if (original != null) {
      _originalOrder = original.map(_canonicalSongId).toList(growable: false);
    }
    final pending = _pendingLogicalQueueSongIds;
    if (pending != null) {
      _pendingLogicalQueueSongIds = List<String>.unmodifiable(
        pending.map(_canonicalSongId),
      );
    }
  }

  /// Copies the ReplayGain the library holds now into the queued songs, after
  /// a sync that changed song tags. The next song then plays at its new gain.
  ///
  /// It never applies a volume, and it leaves the songs that are audible (the
  /// current one, and the incoming one during a cross-fade) alone: every later
  /// volume write for a song re-reads its extras, so a patched current song
  /// would change level mid-song. Extras are matched by song id, so the audible
  /// song's other queue copies keep the old gain too.
  // ponytail: the song that was playing keeps its old gain if it plays again
  // from this queue (previous, repeat); a queue reload picks the new one up.
  Future<void> _refreshQueuedSongReplayGain() async {
    final rows = {
      for (final row in await _libraryDao.getSongsByIds(
        _queueItems.map((item) => item.id).toSet(),
      ))
        row.id: row,
    };
    final audible = <String?>{
      _resolveCurrentQueueMetadata().mediaItem?.id,
      if (_isCrossfading)
        _queueItems.elementAtOrNull(_crossfadeTargetIndex ?? -1)?.id,
    };
    var changed = false;
    for (var i = 0; i < _queueItems.length; i++) {
      final item = _queueItems[i];
      final row = rows[item.id];
      if (row == null || audible.contains(item.id)) continue;
      final gains = navisResolvedPlaybackExtras(song: row)
        ..removeWhere((key, _) => !key.startsWith('replayGain'));
      if (gains.entries.every((e) => item.extras?[e.key] == e.value)) continue;
      _replaceQueueItem(
        i,
        item.copyWith(extras: <String, Object?>{...?item.extras, ...gains}),
      );
      changed = true;
    }
    if (!changed) return;
    queue.add(List<MediaItem>.unmodifiable(_queueItems));
    _emitSnapshot();
    // Boost only, no volume: mpv switches the gain per file from this map, so
    // a natural join reads the next song's new value. The playing song's
    // extras are untouched, so its own boost is unchanged.
    _applyReplayGainBoost();
  }

  String _canonicalSongId(String songId) {
    var current = songId;
    final visited = <String>{};
    while (visited.add(current)) {
      final next = _songIdentityAliases[current];
      if (next == null || next == current) {
        return current;
      }
      current = next;
    }
    return current;
  }
}

/// Where the playing row [current] lands after row [from] moves to [to];
/// null when [to] is null and the playing row is the one that leaves.
int? _rowAfterMove(int current, int from, int? to) {
  if (current == from) return to;
  if (to == null) return from < current ? current - 1 : current;
  if (from < current && to >= current) return current - 1;
  if (from > current && to <= current) return current + 1;
  return current;
}
