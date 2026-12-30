import 'dart:async';
import 'dart:math' as math;

import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/daos/scrobble_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/utils/app_logger.dart';

enum ScrobbleProvider {
  subsonic('subsonic'),
  lastFm('lastfm'),
  listenBrainz('listenbrainz');

  new(this.id);

  final String id;

  static ScrobbleProvider? fromId(String id) {
    for (final provider in values) {
      if (provider.id == id) {
        return provider;
      }
    }
    return null;
  }
}

class ScrobbleTrackPayload {
  const new({
    required this.songId,
    this.title,
    this.artist,
    this.album,
    this.duration,
  });

  final String songId;
  final String? title;
  final String? artist;
  final String? album;
  final Duration? duration;
}

class ListenBrainzScrobbleCredentials {
  const new({required this.userToken});

  final String userToken;
}

/// The token for ListenBrainz scrobbling, or null while the integration
/// policy does not allow `listenbrainz.scrobbling` (master, service and
/// scrobbling switches and a validated token) or no token is stored.
Future<ListenBrainzScrobbleCredentials?> readListenBrainzScrobbleCredentials({
  required IntegrationPolicy policy,
  required Future<String?> Function() readToken,
}) async {
  if (!policy.allows(IntegrationFeature.listenBrainzScrobbling)) {
    return null;
  }
  final token = (await readToken())?.trim() ?? '';
  if (token.isEmpty) {
    return null;
  }
  return ListenBrainzScrobbleCredentials(userToken: token);
}

abstract class ScrobbleService {
  void start();

  Future<void> enqueueNowPlaying({
    required String songId,
    required String sessionKey,
    ScrobbleTrackPayload? track,
  });

  Future<void> enqueueSubmission({
    required String songId,
    required String sessionKey,
    ScrobbleTrackPayload? track,
  });

  Future<void> flushDue();

  Future<void> dispose();
}

class DriftScrobbleService implements ScrobbleService {
  new({
    required this._dao,
    required this._sourceFor,
    required this._readScrobbleEnabled,
    Future<ListenBrainzScrobbleCredentials?> Function()?
    readListenBrainzCredentials,
    ListenBrainzApiClient Function()? createListenBrainzClient,
    this._onListenBrainzInvalidToken,
    required this._readReachable,
    DateTime Function()? now,
    this.nowPlayingRetention = const Duration(hours: 2),
    this.baseRetryDelay = const Duration(seconds: 15),
    this.maxRetryDelay = const Duration(minutes: 30),
    this.dispatchInterval = const Duration(seconds: 30),
  }) : _readListenBrainzCredentials =
           readListenBrainzCredentials ?? (() async => null),
       _createListenBrainzClient =
           createListenBrainzClient ?? ListenBrainzApiClient.new,
       _now = now ?? DateTime.now;

  final ScrobbleDao _dao;
  final SourceFor _sourceFor;
  final bool Function() _readScrobbleEnabled;
  final Future<ListenBrainzScrobbleCredentials?> Function()
  _readListenBrainzCredentials;
  final ListenBrainzApiClient Function() _createListenBrainzClient;
  final void Function()? _onListenBrainzInvalidToken;
  final bool Function() _readReachable;
  final DateTime Function() _now;

  final Duration nowPlayingRetention;
  final Duration baseRetryDelay;
  final Duration maxRetryDelay;
  final Duration dispatchInterval;

  Timer? _dispatchTimer;
  Timer? _dispatchRetryTimer;
  DateTime? _listenBrainzBlockedUntil;
  bool _isDispatching = false;
  bool _started = false;

  @override
  void start() {
    if (_started) {
      return;
    }
    _started = true;
    AppLogger.info('Scrobble service started');
    unawaited(_syncDispatchTimer());
  }

  @override
  Future<void> enqueueNowPlaying({
    required String songId,
    required String sessionKey,
    ScrobbleTrackPayload? track,
  }) {
    return _enqueueForProviders(
      songId: songId,
      submission: false,
      sessionKey: sessionKey,
      track: track,
    );
  }

  @override
  Future<void> enqueueSubmission({
    required String songId,
    required String sessionKey,
    ScrobbleTrackPayload? track,
  }) {
    return _enqueueForProviders(
      songId: songId,
      submission: true,
      sessionKey: sessionKey,
      track: track,
    );
  }

  Future<void> _enqueueForProviders({
    required String songId,
    required bool submission,
    required String sessionKey,
    required ScrobbleTrackPayload? track,
  }) async {
    final providers = await _activeProviders();
    if (providers.isEmpty) {
      return;
    }
    final now = _now();
    for (final provider in providers) {
      await _dao.enqueue(
        songId: songId,
        provider: provider.id,
        submission: submission,
        sessionKey: sessionKey,
        trackTitle: _clean(track?.title),
        artistName: _clean(track?.artist),
        albumName: _clean(track?.album),
        durationSeconds: track?.duration?.inSeconds,
        createdAt: now,
        nextAttemptAt: now,
        // Read for now-playing rows only: plays never expire.
        expiresAt: now.add(nowPlayingRetention),
      );
    }
    _ensureDispatchTimer();
  }

  Future<List<ScrobbleProvider>> _activeProviders() async {
    final providers = <ScrobbleProvider>[];
    if (_readScrobbleEnabled()) {
      providers.add(ScrobbleProvider.subsonic);
    }
    if (await _listenBrainzMayBeActive()) {
      providers.add(ScrobbleProvider.listenBrainz);
    }
    return providers;
  }

  /// Credential storage may be briefly unavailable; an unreadable token is
  /// not an absent one, so listens stay queued for a later flush instead of
  /// being dropped or silently skipping the ListenBrainz provider.
  Future<bool> _listenBrainzMayBeActive() async {
    try {
      return await _readListenBrainzCredentials() != null;
    } on CredentialReadException {
      return true;
    }
  }

  /// How long a flusher owns a row it is delivering. The worst single Subsonic
  /// scrobble is about 45 s (connect + receive timeouts; scrobbles are not
  /// retried), so this must stay above that: raising the API timeouts, or
  /// adding scrobbles to the retry whitelist, means raising it too.
  static const Duration claimDuration = Duration(minutes: 2);

  /// A play the service keeps refusing (the song is gone, no permission) ends
  /// after this many refusals, a day of them at the retry cap, and this age.
  /// No other failure ends a play.
  static const int refusalLimit = 48;
  static const Duration refusalMinAge = Duration(days: 7);

  /// Due rows of the providers that can take them now, one batch for each and
  /// for each server: a long queue of one must not hold back the other.
  Future<List<ScrobbleQueueTableData>> dueEntries({
    bool submissionsOnly = false,
  }) async {
    final blockedUntil = _listenBrainzBlockedUntil;
    final listenBrainz =
        !(blockedUntil != null && _now().isBefore(blockedUntil)) &&
        await _listenBrainzMayBeActive();
    final held = {
      if (!_readScrobbleEnabled()) ScrobbleProvider.subsonic,
      if (!listenBrainz) ScrobbleProvider.listenBrainz,
    };
    final taken = <SubsonicApiClient, int>{};
    return [
      if (!held.contains(ScrobbleProvider.subsonic))
        // ponytail: reads every due play (20,000 rows blocked a desktop debug
        // build for 150 ms); a limit per server in the query once several can
        // be connected.
        ...(await _dao.getDueEntries(
          _now(),
          limit: -1,
          provider: ScrobbleProvider.subsonic.id,
          submissionsOnly: submissionsOnly,
        )).where((row) {
          final api = _sourceFor(row.songId);
          return api != null && (taken[api] = (taken[api] ?? 0) + 1) <= 50;
        }),
      for (final provider in ScrobbleProvider.values)
        if (provider != ScrobbleProvider.subsonic && !held.contains(provider))
          ...await _dao.getDueEntries(
            _now(),
            provider: provider.id,
            submissionsOnly: submissionsOnly,
          ),
    ];
  }

  /// [shouldStop] is checked before each row. [submissionsOnly] leaves
  /// now-playing rows untouched (the background engine never sends stale ones).
  @override
  Future<void> flushDue({
    bool Function()? shouldStop,
    bool submissionsOnly = false,
  }) async {
    if (_isDispatching) {
      return;
    }
    _isDispatching = true;
    try {
      // Turned off: the waiting server plays go, like the ListenBrainz switch.
      if (!_readScrobbleEnabled()) {
        await _dao.clearProvider(ScrobbleProvider.subsonic.id);
      }
      final hasAnyProvider =
          _readScrobbleEnabled() || await _listenBrainzMayBeActive();
      if (!hasAnyProvider) {
        // Unsent listens wait out a rejected token. The ListenBrainz switch
        // and disconnect delete them where the user uses them.
        await _dao.clearAll(
          keepSubmissionsOf: ScrobbleProvider.listenBrainz.id,
        );
        _stopDispatchTimer();
        return;
      }

      if (!_readReachable()) {
        return;
      }

      await _dao.pruneExpired(_now());
      final events = await dueEntries(submissionsOnly: submissionsOnly);
      // Provider ids and servers that cannot take another row in this pass.
      final stopped = <Object>{};
      // Asked at most once a pass per server, when it refuses a play.
      final serverAnswers = <SubsonicApiClient, bool>{};

      if (events.isNotEmpty) {
        AppLogger.debug('Scrobble flush: ${events.length} due event(s)');
      }

      Future<void> release(ScrobbleQueueTableData event) => _dao.reschedule(
        id: event.id,
        attempts: event.attempts,
        nextAttemptAt: event.nextAttemptAt,
        lastError: event.lastError,
      );

      for (final event in events) {
        if (shouldStop?.call() ?? false) {
          break;
        }
        final subsonic = event.provider == ScrobbleProvider.subsonic.id;
        if (stopped.contains(
          subsonic ? _sourceFor(event.songId) : event.provider,
        )) {
          continue;
        }
        // Fresh clock per row: a long pass must not claim with a stale `now`
        // whose claim has already expired for another engine.
        final claimedAt = _now();
        if (!await _dao.tryClaim(
          event.id,
          claimedAt,
          claimedAt.add(claimDuration),
        )) {
          continue;
        }
        // Resolved after the claim, with no wait before the send.
        final source = subsonic ? _sourceFor(event.songId) : null;
        try {
          if (await _dispatchEvent(event, source)) {
            await _dao.markDelivered(event.id);
          } else {
            await release(event);
          }
        } on ListenBrainzRateLimitedException catch (error) {
          _listenBrainzBlockedUntil = error.retryAt;
          await release(event);
        } on ListenBrainzInvalidTokenException catch (_) {
          _onListenBrainzInvalidToken?.call();
          stopped.add(ScrobbleProvider.listenBrainz.id);
          if (event.submission) {
            await release(event);
          } else {
            await _dao.markDelivered(event.id);
          }
        } on _MalformedScrobbleMetadataException catch (_) {
          AppLogger.warning(
            'Dropping ${event.provider} scrobble with incomplete metadata.',
          );
          await _dao.markDelivered(event.id);
        } on Object catch (error) {
          // Every further row would meet the same timeout or rejected login.
          if (source != null &&
              (error is SubsonicConnectionException ||
                  error is SubsonicAuthException)) {
            stopped.add(source);
          }
          if (error is ListenBrainzUnavailableException &&
              error.statusCode != 400) {
            stopped.add(ScrobbleProvider.listenBrainz.id);
          }
          final attempts = event.attempts + 1;
          final nextAttemptAt = _now().add(_retryDelay(attempts));
          if (!event.submission && !event.expiresAt.isAfter(nextAttemptAt)) {
            await _dao.markDelivered(event.id);
            continue;
          }
          // Counted apart from `attempts`, which transport failures raise too.
          var refusal = _isRefusal(error);
          // A proxy answers 404 while its server is down, so a refusal counts
          // only when the server itself answers.
          if (refusal && source != null) {
            final api = source;
            refusal = serverAnswers[api] ??= await _answersPing(api);
            if (!refusal) {
              stopped.add(api);
            }
          }
          final refusals = _refusals(event.lastError) + (refusal ? 1 : 0);
          if (event.submission &&
              refusal &&
              refusals >= refusalLimit &&
              _now().difference(event.createdAt) >= refusalMinAge) {
            AppLogger.warning(
              'Dropping a ${event.provider} play refused $refusals times: '
              '${_redactedError(error)}.',
            );
            await _dao.markDelivered(event.id);
            continue;
          }
          await _dao.reschedule(
            id: event.id,
            attempts: attempts,
            nextAttemptAt: nextAttemptAt,
            lastError: refusals > 0
                ? 'refused:$refusals ${_redactedError(error)}'
                : _redactedError(error),
          );
        }
      }
    } on Object catch (error, stackTrace) {
      AppLogger.warning('Scrobble dispatch failed: $error\n$stackTrace');
    } finally {
      _isDispatching = false;
      await _syncDispatchTimer();
    }
  }

  Future<bool> _dispatchEvent(
    ScrobbleQueueTableData event,
    SubsonicApiClient? source,
  ) async {
    final provider =
        ScrobbleProvider.fromId(event.provider) ?? ScrobbleProvider.subsonic;
    switch (provider) {
      case ScrobbleProvider.subsonic:
        if (!_readScrobbleEnabled() || source == null) {
          return false;
        }
        await source.scrobble(
          event.songId,
          submission: event.submission,
          time: event.createdAt,
        );
        return true;

      case ScrobbleProvider.lastFm:
        // Last.fm scrobbling has been removed. Drop old queued Last.fm rows
        // created by previous versions instead of retrying them forever.
        return true;

      case ScrobbleProvider.listenBrainz:
        if (_listenBrainzBlockedUntil != null &&
            _now().isBefore(_listenBrainzBlockedUntil!)) {
          return false;
        }
        final credentials = await _readListenBrainzCredentials();
        if (credentials == null) {
          return false;
        }
        final track = _validatedExternalTrack(
          title: event.trackTitle,
          artist: event.artistName,
        );
        final client = _createListenBrainzClient();
        try {
          if (event.submission) {
            await client.submitSingleListen(
              userToken: credentials.userToken,
              artist: track.artist,
              track: track.title,
              listenedAt: event.createdAt,
              album: _clean(event.albumName),
              duration: event.durationSeconds,
            );
          } else {
            await client.sendPlayingNow(
              userToken: credentials.userToken,
              artist: track.artist,
              track: track.title,
              album: _clean(event.albumName),
              duration: event.durationSeconds,
            );
          }
        } on ListenBrainzInvalidTokenException {
          // A late refusal of a replaced token must not switch off the new one.
          String? stored;
          try {
            stored = (await _readListenBrainzCredentials())?.userToken;
          } on Object {
            // Unreadable, or the provider is disposed: the row just waits.
          }
          if (stored == credentials.userToken) {
            rethrow;
          }
          return false;
        } finally {
          final deadline = client.rateLimitedUntil;
          if (deadline != null &&
              (_listenBrainzBlockedUntil == null ||
                  deadline.isAfter(_listenBrainzBlockedUntil!))) {
            _listenBrainzBlockedUntil = deadline;
          }
        }
        return true;
    }
  }

  Duration _retryDelay(int attempts) {
    // Bounded: rows wait without limit, and 2^60 overflows to no delay.
    final exponent = math.min(math.max(0, attempts - 1), 16);
    final base = baseRetryDelay.inSeconds * math.pow(2, exponent);
    final capped = math.min(base.toInt(), maxRetryDelay.inSeconds);
    return Duration(seconds: capped);
  }

  Future<bool> _answersPing(SubsonicApiClient api) async {
    try {
      await api.ping();
      return true;
    } on SubsonicException {
      return false;
    }
  }

  /// The service was reached and said no to this row. Authentication (40-44,
  /// 401, 403), timeouts, rate limits, other 5xx and transport errors are not
  /// that.
  bool _isRefusal(Object error) => switch (error) {
    SubsonicApiException(:final code) => const {
      0, 10, 20, 30, 50, 60, 70, // Subsonic
      400, 404, 405, 410, 501, // HTTP
    }.contains(code),
    ListenBrainzUnavailableException(:final statusCode) => statusCode == 400,
    _ => false,
  };

  int _refusals(String? lastError) => int.parse(
    RegExp(r'^refused:(\d+)').firstMatch(lastError ?? '')?[1] ?? '0',
  );

  ({String title, String artist}) _validatedExternalTrack({
    required String? title,
    required String? artist,
  }) {
    final normalizedTitle = _clean(title);
    final normalizedArtist = _clean(artist);
    if (normalizedTitle == null || normalizedArtist == null) {
      throw const _MalformedScrobbleMetadataException();
    }
    return (title: normalizedTitle, artist: normalizedArtist);
  }

  String? _clean(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  String _redactedError(Object error) => error.runtimeType.toString();

  @override
  Future<void> dispose() async {
    _started = false;
    _stopDispatchTimer();
    _dispatchRetryTimer?.cancel();
    _dispatchRetryTimer = null;
  }

  void _ensureDispatchTimer() {
    _dispatchTimer ??= Timer.periodic(dispatchInterval, (_) {
      unawaited(flushDue());
    });
  }

  void _stopDispatchTimer() {
    _dispatchTimer?.cancel();
    _dispatchTimer = null;
  }

  Future<void> _syncDispatchTimer() async {
    if (!_started) {
      return;
    }

    try {
      final count = await _dao.countEntries();
      if (!_started) return;
      if (count > 0) {
        _dispatchRetryTimer?.cancel();
        _dispatchRetryTimer = null;
        _ensureDispatchTimer();
      } else {
        _stopDispatchTimer();
      }
    } on Object catch (error) {
      if (!_started) return;
      if (!_isDatabaseLocked(error)) {
        rethrow;
      }
      AppLogger.warning(
        'Scrobble timer sync deferred: database is locked during startup.',
      );
      _dispatchRetryTimer?.cancel();
      _dispatchRetryTimer = Timer(const Duration(seconds: 2), () {
        _dispatchRetryTimer = null;
        unawaited(_syncDispatchTimer());
      });
    }
  }

  bool _isDatabaseLocked(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('database is locked');
  }
}

class _MalformedScrobbleMetadataException implements Exception {
  const new();
}
