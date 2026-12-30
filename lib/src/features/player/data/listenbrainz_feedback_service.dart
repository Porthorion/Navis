import 'dart:async';

import 'package:dio/dio.dart';
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/database/daos/listenbrainz_feedback_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/utils/app_logger.dart';

class ListenBrainzFeedbackCredentials {
  const new({required this.userToken});

  final String userToken;
}

class ListenBrainzFeedbackService {
  new({
    required this._dao,
    required this._libraryDao,
    required this._readCredentials,
    required this._createClient,
    required this._readReachable,
    this._onInvalidToken,
  });

  final ListenBrainzFeedbackDao _dao;
  final LibraryDao _libraryDao;
  final Future<ListenBrainzFeedbackCredentials?> Function() _readCredentials;
  final ListenBrainzApiClient Function() _createClient;
  final bool Function() _readReachable;
  final void Function()? _onInvalidToken;

  /// The shortest wait after a run that left due likes behind.
  static const _minRetryDelay = Duration(minutes: 1);

  bool _flushing = false;
  bool _flushAgain = false;
  bool _disposed = false;
  Timer? _retryTimer;

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
  }

  /// Credential storage may be briefly unavailable; queued feedback stays
  /// queued and is retried on the next flush instead of failing dispatch.
  Future<ListenBrainzFeedbackCredentials?>
  _readCredentialsWhenAvailable() async {
    try {
      return await _readCredentials();
    } on CredentialReadException {
      return null;
    }
  }

  Future<void> enqueueSongFeedback(String songId, {required bool liked}) async {
    final credentials = await _readCredentialsWhenAvailable();
    // Without a token nothing new is queued, but a waiting like must follow
    // later changes, or a rejected token would send the old state.
    if (credentials == null && !await _dao.hasFeedback(songId)) {
      return;
    }
    final song = await _libraryDao.getSongById(songId);
    final title = song?.title.trim() ?? '';
    final artist = song?.artistName?.trim() ?? '';
    if (song == null || title.isEmpty || artist.isEmpty) {
      AppLogger.debug(
        'ListenBrainz feedback skipped for $songId: missing local metadata.',
      );
      return;
    }
    await _dao.queueFeedback(
      songId: song.id,
      score: liked ? 1 : 0,
      recordingMbid: song.recordingMbid,
      title: title,
      artist: artist,
      album: song.albumName,
    );
    unawaited(flush());
  }

  Future<void> flush() async {
    if (_flushing) {
      _flushAgain = true;
      return;
    }
    if (_disposed || !_readReachable()) {
      return;
    }
    _flushing = true;
    _retryTimer?.cancel();
    try {
      Duration? retryIn;
      do {
        _flushAgain = false;
        retryIn = await _sendDue();
      } while (_flushAgain && !_disposed);
      if (retryIn != null && !_disposed) {
        _retryTimer = Timer(retryIn, () => unawaited(flush()));
      }
    } finally {
      _flushing = false;
    }
  }

  /// Sends due likes one at a time until none is left, then says when to look
  /// again: null while nothing can be sent or nothing waits.
  ///
  /// The queue is read before every request, so a like changed meanwhile goes
  /// out in its new state. A change replaces the row under a new id, so removing
  /// or marking the sent one leaves the newer one alone.
  Future<Duration?> _sendDue() async {
    final client = _createClient();
    while (!_disposed && _readReachable()) {
      // Read for every like: the account may change during a long run.
      final ListenBrainzFeedbackCredentials? credentials;
      try {
        credentials = await _readCredentials();
      } on CredentialReadException {
        // Nothing else asks again once the store can be read.
        return await _untilNextAttempt(_minRetryDelay);
      }
      if (credentials == null) {
        return null;
      }
      final due = await _dao.getDueFeedback(now: DateTime.now(), limit: 1);
      if (_disposed) {
        return null;
      }
      if (due.isEmpty) {
        return await _untilNextAttempt(Duration.zero);
      }
      final entry = due.single;
      final token = credentials.userToken;
      try {
        var recordingMbid = entry.recordingMbid?.trim() ?? '';
        if (recordingMbid.isEmpty) {
          final lookup = await client.lookupRecordingMbid(
            userToken: token,
            title: entry.title,
            artist: entry.artist,
            album: entry.album,
          );
          // The lookup takes a while: a sign-out or another token may be in.
          if (!await _isCurrent(token)) {
            return await _untilNextAttempt(_minRetryDelay);
          }
          recordingMbid = lookup?.trim() ?? '';
          if (recordingMbid.isEmpty) {
            AppLogger.debug(
              'ListenBrainz feedback dropped for ${entry.songId}: '
              'metadata lookup returned no recording MBID.',
            );
            await _dao.removeFeedback(entry.id);
            continue;
          }
          await _libraryDao.updateSongRecordingMbid(
            entry.songId,
            recordingMbid,
          );
          await _dao.updateRecordingMbid(entry.id, recordingMbid);
        }
        await client.submitRecordingFeedback(
          userToken: token,
          recordingMbid: recordingMbid,
          score: entry.score,
        );
        await _dao.removeFeedback(entry.id);
      } on ListenBrainzInvalidTokenException {
        // A late refusal of a replaced token must not switch off the new one.
        if (!await _isCurrent(token)) {
          return await _untilNextAttempt(_minRetryDelay);
        }
        // The like waits for a token of the same account.
        _onInvalidToken?.call();
        return null;
      } on ListenBrainzUnavailableException catch (error) {
        await _dao.markAttemptFailed(entry, error.toString());
        return await _untilNextAttempt(_minRetryDelay);
      } on DioException catch (error) {
        await _dao.markAttemptFailed(entry, error.toString());
        // The service, not this like: the rest would meet the same answer.
        final status = error.response?.statusCode ?? 0;
        if (status == 429 || status >= 500 || _isConnectivityError(error)) {
          return await _untilNextAttempt(_minRetryDelay);
        }
      } on Object catch (error) {
        await _dao.markAttemptFailed(entry, error.toString());
      }
    }
    return null;
  }

  Future<Duration?> _untilNextAttempt(Duration atLeast) async {
    if (_disposed) {
      return null;
    }
    final now = DateTime.now();
    final next = await _dao.getNextAttemptAt(now: now);
    if (next == null) {
      return null;
    }
    final wait = next.difference(now);
    return wait < atLeast ? atLeast : wait;
  }

  /// Whether the run may still act for [token]: it is the stored one and the
  /// service is not disposed. A store that cannot be read says no.
  Future<bool> _isCurrent(String token) async {
    // Checked first too: a disposed provider can no longer read.
    if (_disposed) {
      return false;
    }
    final stored = await _readCredentialsWhenAvailable();
    return !_disposed && stored?.userToken == token;
  }

  bool _isConnectivityError(DioException error) {
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.unknown;
  }
}

/// The token for love/hate feedback, or null while the integration policy
/// does not allow `listenbrainz.feedback` (master, service and feedback
/// switches and a validated token) or no token is stored.
Future<ListenBrainzFeedbackCredentials?> readListenBrainzFeedbackCredentials({
  required IntegrationPolicy policy,
  required Future<String?> Function() readToken,
}) async {
  if (!policy.allows(IntegrationFeature.listenBrainzFeedback)) {
    return null;
  }
  final token = (await readToken())?.trim() ?? '';
  if (token.isEmpty) {
    return null;
  }
  return ListenBrainzFeedbackCredentials(userToken: token);
}
