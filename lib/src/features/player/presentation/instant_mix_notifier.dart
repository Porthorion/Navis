import 'dart:async';

import 'package:audio_service/audio_service.dart'
    show AudioServiceRepeatMode, AudioServiceShuffleMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/player/data/recommendation_service.dart';
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/recommendation_session_coordinator.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/song_id_utils.dart';

/// Maximum duration a single refill fetch is allowed to run before it is
/// cancelled and the refilling flag is reset.
const _kRefillTimeout = Duration(seconds: 30);

/// Guard against rapid repeated refill attempts from playback ticks.
const _kMinimumRefillInterval = Duration(milliseconds: 1200);

/// Global notifier that manages the Instant Mix auto-refill mode.
///
/// When `active`, this notifier watches the playback queue and automatically
/// appends similar tracks whenever at most [kRecommendationRefillLowWater]
/// mix tracks remain after the current position. The seed song is updated each
/// cycle to the currently-playing track, keeping the recommendations fresh.
///
/// The provider is intentionally **not** `autoDispose` — the Instant Mix
/// session should persist across navigation until explicitly deactivated or
/// the queue is cleared by the user.
class InstantMixNotifier extends Notifier<InstantMixState> {
  /// [now] lets tests step the refill backoff without waiting, and
  /// [refillTimeout] shortens the stall limit of a refill fetch.
  new({DateTime Function()? now, Duration? refillTimeout})
    : _now = now ?? DateTime.now,
      _refillTimeout = refillTimeout ?? _kRefillTimeout;

  final DateTime Function() _now;
  final Duration _refillTimeout;

  /// The session whose refill is running. It prevents overlapping refills of
  /// one session even before the Riverpod state update is observed, while a
  /// new activation (a new session) starts its own refill at once.
  RecommendationSession? _refillingSession;

  /// Songs this mix appended. Refill counts only these after the current
  /// song, so queue edits and songs added later do not skew it.
  Set<String>? _mixSongIds;
  DateTime? _nextRefillAllowedAt;
  bool _activationInProgress = false;
  bool _suppressActivationSeedSnapshot = false;
  RecommendationSession? _session;
  Timer? _retryTimer;
  int _transientFailures = 0;

  /// Identifies the refill whose answer still counts. A new refill and a
  /// timeout bump it, so a fetch that answers after being given up on queues
  /// nothing, changes no state and counts no failure.
  int _refillEpoch = 0;

  /// The seed a refill found nothing new for (or failed five times in a row
  /// on). Refills on that song return at once; the next current song re-arms
  /// the mix.
  String? _parkedSeedSongId;

  @override
  InstantMixState build() {
    ref.listen<PlaybackSnapshot>(playerStateProvider, _onSnapshotChanged);
    ref.listen<int>(regularQueueReplacementEpochProvider, (prev, next) {
      if (state.active) {
        deactivate();
      }
    });
    ref.listen<RecommendationSessionStatus>(recommendationSessionProvider, (
      previous,
      next,
    ) {
      final session = _session;
      if (session != null && next.generation != session.generation) {
        deactivate();
      }
    });
    ref.onDispose(() => _retryTimer?.cancel());
    return const InstantMixState.inactive();
  }

  /// True during the first refill of a mix the app started by itself: a
  /// failure ends it without an error and leaves the queue alone (#1035).
  bool _quietStart = false;

  InstantMixState _failed(InstantMixError error) => _quietStart
      ? const InstantMixState.inactive()
      : InstantMixState(error: error);

  /// The queue as it is now, when the start only appends to it. A start the
  /// app made never retains: the queue already is the tapped song, or holds
  /// what the user did since, and a retain would cancel an edit still running
  /// and reset repeat and shuffle (#1035). Null for a start by hand.
  PlaybackSnapshot? _queueToKeep() => _quietStart
      ? ref.read(audioHandlerProvider)?.snapshot ??
            ref.read(playerStateProvider)
      : null;

  Future<void> activate(String seedSongId, {bool automatic = false}) async {
    final normalizedSeedSongId = seedSongId.trim();
    if (normalizedSeedSongId.isEmpty) {
      return;
    }
    _mixSongIds = null;
    _nextRefillAllowedAt = null;
    _transientFailures = 0;
    _parkedSeedSongId = null;
    _retryTimer?.cancel();
    final coordinator = ref.read(recommendationSessionProvider.notifier);
    final session = coordinator.start(
      RecommendationMode.serverMix,
      seedId: normalizedSeedSongId,
    );
    _session = session;
    _quietStart = automatic;
    _activationInProgress = true;
    _suppressActivationSeedSnapshot = true;
    state = InstantMixState(active: true, seedSongId: normalizedSeedSongId);
    try {
      await _refill(normalizedSeedSongId, isInitial: true);
    } finally {
      // A newer activation owns the flag now.
      if (identical(_session, session)) {
        _activationInProgress = false;
        _quietStart = false;
      }
    }
  }

  void deactivate() {
    final session = _session;
    if (session != null) {
      ref.read(recommendationSessionProvider.notifier).stop(session);
    }
    _session = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _transientFailures = 0;
    _parkedSeedSongId = null;
    _mixSongIds = null;
    _nextRefillAllowedAt = null;
    _activationInProgress = false;
    _quietStart = false;
    _suppressActivationSeedSnapshot = false;
    state = const InstantMixState.inactive();
  }

  Future<void> toggle(String? currentSongId) async {
    if (state.active) {
      deactivate();
    } else if (currentSongId != null) {
      await activate(currentSongId);
    }
  }

  void clearError() {
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }

  void _onSnapshotChanged(PlaybackSnapshot? prev, PlaybackSnapshot next) {
    if (!state.active) return;
    if (_activationInProgress) return;
    if (_consumeActivationSeedSnapshot(next)) return;
    if (next.isRadioMode) return;
    if (state.refilling || state.error != null) return;

    if (next.queueSongIds.isEmpty) {
      _mixSongIds = null;
      state = const InstantMixState.inactive();
      return;
    }

    final currentIndex = next.currentIndex ?? 0;
    final remaining = _mixRemainingAfterCurrent(currentIndex, next);

    if (remaining <= kRecommendationRefillLowWater) {
      final nextAllowed = _nextRefillAllowedAt;
      if (nextAllowed != null && _now().isBefore(nextAllowed)) {
        return;
      }
      final seedSongId = next.currentSongId ?? state.seedSongId;
      if (seedSongId != null) {
        unawaited(_refill(seedSongId));
      }
    }
  }

  int _mixRemainingAfterCurrent(int currentIndex, PlaybackSnapshot snapshot) {
    return mixSongsAfterCurrent(snapshot, currentIndex, _mixSongIds);
  }

  bool _consumeActivationSeedSnapshot(PlaybackSnapshot snapshot) {
    if (!_suppressActivationSeedSnapshot) {
      return false;
    }
    final seedSongId = state.seedSongId;
    final isRetainedSeedQueue =
        seedSongId != null &&
        snapshot.queueSongIds.length == 1 &&
        snapshot.queueSongIds.first == seedSongId &&
        (snapshot.currentSongId == null ||
            snapshot.currentSongId == seedSongId) &&
        (snapshot.currentIndex == null || snapshot.currentIndex == 0);
    if (!isRetainedSeedQueue) {
      return false;
    }
    _suppressActivationSeedSnapshot = false;
    return true;
  }

  /// Whether [session] is still the active mix. A refill of a superseded
  /// session (the user started another mix) must not touch state or queue.
  bool _isCurrent(RecommendationSession session) =>
      identical(_session, session) &&
      ref.read(recommendationSessionProvider.notifier).owns(session);

  Future<void> _refill(String seedSongId, {bool isInitial = false}) async {
    final refillSession = _session;
    if (refillSession == null) return;
    // Only a refill of this same session blocks. Starting a mix replaces the
    // session and cancels the old fetch, so its first refill runs at once
    // instead of waiting, "preparing", for the superseded one.
    if (identical(_refillingSession, refillSession) || state.refilling) return;
    if (!isInitial && _parkedSeedSongId != null) {
      if (_parkedSeedSongId == seedSongId) {
        // The last song found nothing new and nothing can extend the queue.
        if (_mixCannotExtend(ref.read(playerStateProvider))) deactivate();
        return;
      }
      _parkedSeedSongId = null;
      _transientFailures = 0;
      AppLogger.debug('InstantMix: seed changed, refill re-armed');
    }
    _refillingSession = refillSession;
    final epoch = ++_refillEpoch;
    state = state.copyWith(refilling: true, seedSongId: seedSongId);

    try {
      await _doRefill(
        seedSongId,
        refillSession,
        epoch,
        isInitial: isInitial,
      ).timeout(
        _refillTimeout,
        onTimeout: () {
          if (!ref.mounted || !_isCurrent(refillSession)) return;
          // Give up on this fetch: whatever it answers later is dropped.
          _refillEpoch++;
          AppLogger.debug(
            'InstantMix: refill timed out after ${_refillTimeout.inSeconds}s '
            '— resetting',
          );
          if (!isInitial) {
            // A stalled server may recover: retry quietly like a failed
            // connection, and keep the session.
            _scheduleTransientRetry(seedSongId, 'timeout');
            return;
          }
          ref.read(recommendationSessionProvider.notifier).stop(refillSession);
          state = _failed(InstantMixError.networkError);
        },
      );
    } on Object catch (error, stackTrace) {
      if (!ref.mounted || !_isCurrent(refillSession)) return;
      AppLogger.debug('InstantMix refill failed: $error\n$stackTrace');
      if (isInitial) {
        state = _failed(InstantMixError.networkError);
        _reportFailed(refillSession, InstantMixError.networkError);
        return;
      }
      if (state.active) {
        _scheduleTransientRetry(seedSongId, 'networkFailure');
      }
    } finally {
      if (identical(_refillingSession, refillSession)) {
        _refillingSession = null;
      }
      if (ref.mounted &&
          _isCurrent(refillSession) &&
          state.active &&
          state.refilling) {
        state = state.copyWith(refilling: false);
      }
    }
  }

  Future<void> _doRefill(
    String seedSongId,
    RecommendationSession session,
    int epoch, {
    bool isInitial = false,
  }) async {
    final coordinator = ref.read(recommendationSessionProvider.notifier);
    final previousQueue = isInitial ? ref.read(playerStateProvider) : null;
    var queueChangeAttempted = false;
    try {
      final batch = await session.withCancelToken(
        (cancelToken) => ref
            .read(recommendationServiceProvider)
            .serverMix(seedSongId, count: 50, cancelToken: cancelToken),
      );
      if (!ref.mounted) return;
      if (!coordinator.owns(session)) return;
      if (epoch != _refillEpoch) return;
      coordinator.report(
        session,
        stage: 'prepared',
        source: batch.source.name,
        candidateCount: batch.songs.length,
      );
      // Mid-mix, an empty batch is a failed connection to retry or nothing
      // new to wait out. A server without the endpoints still ends the mix,
      // but a remote song it cannot address (no library copy) only has
      // nothing to mix from.
      if (batch.songs.isEmpty &&
          !isInitial &&
          (batch.issue != RecommendationIssue.unsupported ||
              !isServerAddressableSongId(seedSongId))) {
        if (batch.issue == RecommendationIssue.networkFailure) {
          _scheduleTransientRetry(seedSongId, 'networkFailure');
        } else {
          _park(session, seedSongId);
        }
        return;
      }
      if (batch.songs.isEmpty) {
        state = _failed(
          batch.issue == RecommendationIssue.unsupported
              ? InstantMixError.unsupported
              : InstantMixError.networkError,
        );
        coordinator.report(
          session,
          stage: 'failed',
          errorCategory: batch.issue.name,
        );
        return;
      }
      var songs = batch.songs;
      if (isInitial) {
        // The handler loads the seed from the database when it is neither
        // playing nor queued; a seed it cannot load would clear the queue.
        final loadable = await ref
            .read(queueProvider.notifier)
            .ensureSeedLoadable(
              ref.read(playerStateProvider),
              seedSongId,
              () => session.withCancelToken((cancelToken) {
                final source = ref.read(sourceForProvider)(seedSongId);
                if (source == null) {
                  throw const SubsonicConnectionException(
                    'The server is unavailable.',
                  );
                }
                return source.api.getSong(
                  source.rawId,
                  cancelToken: cancelToken,
                );
              }),
            );
        // The store awaited; a newer mix must not be retained over or failed.
        if (!ref.mounted) return;
        if (!coordinator.owns(session)) return;
        if (epoch != _refillEpoch) return;
        if (!loadable) {
          state = _failed(InstantMixError.networkError);
          _reportFailed(session, InstantMixError.networkError);
          return;
        }
        final kept = _queueToKeep();
        if (kept == null) {
          queueChangeAttempted = true;
          await ref
              .read(queueProvider.notifier)
              .retainCurrentAsQueue(seedSongId);
        } else if (kept.isRadioMode || kept.queueSongIds.isEmpty) {
          deactivate();
          return;
        } else {
          // Append after what is there, without repeating it.
          songs = songs
              .where((s) => !kept.queueSongIds.contains(s.id.trim()))
              .toList();
        }
        if (!ref.mounted) return;
        if (!coordinator.owns(session)) return;
        if (epoch != _refillEpoch) return;
      }
      final queuedCount = await _queueMixSongs(songs, session, epoch);
      if (!ref.mounted) return;
      if (!coordinator.owns(session)) return;
      if (epoch != _refillEpoch) return;
      if (queuedCount <= 0) {
        if (queueChangeAttempted && previousQueue != null) {
          await _restorePreviousQueue(previousQueue, session);
        }
        if (isInitial) {
          state = _failed(InstantMixError.networkError);
          _reportFailed(session, InstantMixError.networkError);
        } else {
          _park(session, seedSongId);
        }
        return;
      }
      _transientFailures = 0;
      _retryTimer?.cancel();
      state = state.copyWith(refilling: false);
      coordinator.report(session, stage: 'active', insertedCount: queuedCount);
    } on SubsonicNotFoundException {
      if (!ref.mounted || !_isCurrent(session) || epoch != _refillEpoch) {
        return;
      }
      state = _failed(InstantMixError.unsupported);
      _reportFailed(session, InstantMixError.unsupported);
    } on Object catch (error, stackTrace) {
      if (!ref.mounted || epoch != _refillEpoch) return;
      if (queueChangeAttempted && previousQueue != null) {
        await _restorePreviousQueue(previousQueue, session);
      }
      AppLogger.debug('InstantMix _doRefill error: $error\n$stackTrace');
      if (!_isCurrent(session)) return;
      if (isInitial) {
        state = _failed(InstantMixError.networkError);
        _reportFailed(session, InstantMixError.networkError);
        return;
      }
      if (state.active) {
        _scheduleTransientRetry(seedSongId, 'networkFailure');
      }
    }
  }

  /// Ends [session] as failed so it does not keep reading "preparing". A
  /// refill reports only its own session; a newer one is left alone.
  void _reportFailed(RecommendationSession session, InstantMixError error) {
    ref
        .read(recommendationSessionProvider.notifier)
        .report(session, stage: 'failed', errorCategory: error.name);
  }

  /// Whether nothing can extend the queue past the current song: it is the
  /// last one and repeat is off.
  bool _mixCannotExtend(PlaybackSnapshot snapshot) =>
      snapshot.repeatMode == AudioServiceRepeatMode.none &&
      snapshot.currentIndex == snapshot.queueSongIds.length - 1;

  /// A refill from [seedSongId] found nothing new, which is no failure: wait
  /// for the next current song.
  void _park(RecommendationSession session, String seedSongId) {
    _parkedSeedSongId = seedSongId;
    _transientFailures = 0;
    _retryTimer?.cancel();
    _nextRefillAllowedAt = null;
    state = state.copyWith(refilling: false);
    ref
        .read(recommendationSessionProvider.notifier)
        .report(session, stage: 'active', retryCount: 0);
    AppLogger.debug(
      'InstantMix: seed spent, waiting for the next song seed=$seedSongId',
    );
    // The user may have skipped while this refill ran (snapshots are ignored
    // meanwhile), and steady playback sends no further one.
    if (ref.read(playerStateProvider).currentSongId?.trim() != seedSongId) {
      scheduleMicrotask(() {
        if (ref.mounted) {
          _onSnapshotChanged(null, ref.read(playerStateProvider));
        }
      });
    }
  }

  void _scheduleTransientRetry(String seedSongId, String reason) {
    final session = _session;
    if (session == null || !state.active) return;
    _transientFailures++;
    final exhausted = _transientFailures >= 5;
    final delay = Duration(
      seconds: 3 * (1 << (_transientFailures - 1).clamp(0, 4)),
    );
    // Exhausted: wait for the next song, silently; it re-arms the mix.
    if (exhausted) _parkedSeedSongId = seedSongId;
    _nextRefillAllowedAt = exhausted ? null : _now().add(delay);
    state = state.copyWith(refilling: false, clearError: true);
    ref
        .read(recommendationSessionProvider.notifier)
        .report(
          session,
          stage: exhausted ? 'retryExhausted' : 'retryPending',
          errorCategory: reason,
          retryCount: _transientFailures,
        );
    _retryTimer?.cancel();
    if (!exhausted) {
      _retryTimer = Timer(delay, () {
        if (ref.mounted &&
            ref.read(recommendationSessionProvider.notifier).owns(session)) {
          // Follow the current song, as a skip during the backoff moves on.
          unawaited(
            _refill(ref.read(playerStateProvider).currentSongId ?? seedSongId),
          );
        }
      });
    }
  }

  Future<void> _restorePreviousQueue(
    PlaybackSnapshot snapshot,
    RecommendationSession session,
  ) async {
    if (!ref.read(recommendationSessionProvider.notifier).owns(session)) return;
    try {
      await ref
          .read(queueProvider.notifier)
          .replace(
            snapshot.queueSongIds,
            startIndex: snapshot.currentIndex ?? 0,
            autoPlay: snapshot.playing,
            expandMatchFlows: false,
            // A shuffled queue stays shuffled; the queue ids are its play order.
            originalOrder: snapshot.shuffleMode == AudioServiceShuffleMode.all
                ? snapshot.queueSongIds
                : null,
            notifyMixSessionReset: false,
          );
    } on Object {
      // The original insertion failure remains the surfaced result.
    }
  }

  Future<int> _queueMixSongs(
    List<Song> songs,
    RecommendationSession session,
    int epoch,
  ) async {
    if (songs.isEmpty) {
      return 0;
    }
    try {
      final result = await ref
          .read(queueProvider.notifier)
          .appendRecommendationTracks(
            songs,
            expandMatchFlows: false,
            onlyOntoQueue: _quietStart,
            // The queue checks this after its own awaits, so a refill that
            // timed out meanwhile appends nothing.
            isCurrent: () =>
                ref.mounted &&
                epoch == _refillEpoch &&
                ref.read(recommendationSessionProvider.notifier).owns(session),
          );
      final queuedCount = result.count;
      if (queuedCount > 0) {
        (_mixSongIds ??= <String>{}).addAll(result.insertedIds);
        _nextRefillAllowedAt = _now().add(_kMinimumRefillInterval);
      }
      return queuedCount;
    } on Object catch (error, stackTrace) {
      AppLogger.debug('InstantMix queue failed: $error\n$stackTrace');
      rethrow;
    }
  }
}

final instantMixProvider =
    NotifierProvider<InstantMixNotifier, InstantMixState>(
      InstantMixNotifier.new,
    );
