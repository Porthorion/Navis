import 'package:uuid/uuid.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/daos/star_sync_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/song_id_utils.dart';

/// One network writer for local likes and ratings. Only acknowledgement of the
/// current queue version removes it; every failure retains the user's intent.
class AnnotationSyncDispatcher {
  new({
    required this._dao,
    required this._sourceFor,
    required this._readAccountIdentity,
    required this._canConnect,
    this._onUnreachable,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final StarSyncDao _dao;
  final SourceFor _sourceFor;
  final Future<String?> Function() _readAccountIdentity;
  final bool Function() _canConnect;
  // Once per pass, after a row could not reach its server. Must not block.
  final void Function()? _onUnreachable;
  final DateTime Function() _now;
  StreamSubscription<List<StarSyncQueueTableData>>? _subscription;
  Timer? _timer;
  Timer? _leaseHeartbeat;
  Future<void>? _inFlight;
  CancelToken? _cancelToken;
  bool _disposed = false;
  String? _activeOwner;

  void start() {
    _subscription ??= _dao.watchPendingActions().listen((_) => _kick());
    _kick();
  }

  void _kick() {
    if (_disposed) return;
    unawaited(flush().catchError(_logDeferred));
  }

  Future<void> sessionChanged() async {
    if (_disposed) return;
    _cancelToken?.cancel();
    await _dao.releaseAuthenticationFailures();
    await flush();
  }

  /// Sends at once what waited because the server could not be reached.
  Future<void> serverReachable() async {
    try {
      // A row that fails in a running pass must not keep its wait.
      while (_inFlight != null) {
        // The pass's own caller reports its error.
        await _inFlight?.catchError((Object _) {});
      }
      if (_disposed) return;
      await _dao.releaseConnectionFailures();
      await flush();
    } on Object catch (error) {
      _logDeferred(error);
    }
  }

  static void _logDeferred(Object error) =>
      AppLogger.warning('Annotation dispatch deferred: ${error.runtimeType}.');

  Future<void> flush() {
    if (_disposed) return Future<void>.value();
    return _inFlight ??= Future<void>(_drain).whenComplete(() async {
      _inFlight = null;
      await _scheduleNext();
    });
  }

  Future<void> _drain() async {
    if (_disposed) return;
    // Before anything that returns early: a stretched row is never due.
    await _dao.releaseStretchedWaits(_now());
    if (_disposed || !_canConnect()) return;
    if (await _next(const {}) == null || _disposed) return;
    if (await _readAccountIdentity() == null || _disposed) return;
    final owner = const Uuid().v4();
    if (!await _dao.acquireDispatchLease(owner, _now())) return;
    if (_disposed) {
      await _dao.releaseDispatchLease(owner);
      return;
    }
    _activeOwner = owner;
    var owned = true;
    final heartbeat = _leaseHeartbeat = Timer.periodic(
      const Duration(seconds: 10),
      (_) async {
        try {
          owned = await _dao.renewDispatchLease(owner, _now());
        } on Object {
          owned = false;
        }
        if (!owned && _activeOwner == owner) _cancelToken?.cancel();
      },
    );
    try {
      await _drainOwned(owner, () => owned);
    } finally {
      heartbeat.cancel();
      if (identical(_leaseHeartbeat, heartbeat)) _leaseHeartbeat = null;
      if (_activeOwner == owner) _activeOwner = null;
      await _dao.releaseDispatchLease(owner);
    }
  }

  static bool _isDeliverable(StarSyncQueueTableData row) =>
      row.itemType != 'song' || isServerAddressableSongId(row.itemId);

  /// The oldest due row that a connected server owns and that is not in
  /// [stopped], with that server.
  Future<({StarSyncQueueTableData entry, SubsonicApiClient source})?> _next(
    Set<SubsonicApiClient> stopped,
  ) async {
    ({StarSyncQueueTableData entry, SubsonicApiClient source})? sendable(
      StarSyncQueueTableData entry,
    ) {
      final source = _sourceFor(entry.itemId);
      return source == null || stopped.contains(source)
          ? null
          : (entry: entry, source: source);
    }

    final head = await _dao.nextDue(_now());
    if (head == null || _disposed) return null;
    final first = sendable(head);
    if (first != null) return first;
    // ponytail: reads the whole queue, only while the head is blocked.
    final now = _now();
    final queued = await _dao.getPendingActions();
    if (_disposed) return null;
    for (final row in queued) {
      if (!_isDeliverable(row) || (row.notBefore?.isAfter(now) ?? false)) {
        continue;
      }
      final next = sendable(row);
      if (next != null) return next;
    }
    return null;
  }

  Future<void> _drainOwned(String owner, bool Function() stillOwned) async {
    // Servers that cannot take another row in this pass.
    final stopped = <SubsonicApiClient>{};
    // Gateway errors in a row per server.
    final gatewayErrors = <SubsonicApiClient, int>{};
    var reported = false;
    // Bound one wake-up; a persisted remainder is picked up by the timer.
    for (
      var count = 0;
      count < 50 && !_disposed && stillOwned() && _canConnect();
      count++
    ) {
      final account = await _readAccountIdentity();
      if (account == null) return;
      final next = await _next(stopped);
      if (next == null || _disposed) return;
      final entry = next.entry;
      final client = next.source;
      if (!await _dao.renewDispatchLease(owner, _now())) return;
      // The last wait before the send: a sign-in with another account deletes
      // the row before its client exists.
      if (!await _dao.isCurrent(entry.id)) continue;
      if (_disposed) return;
      final source = _sourceFor(entry.itemId);
      if (source == null || !identical(source, client)) continue;
      final token = CancelToken();
      _cancelToken = token;
      try {
        if (entry.operation == 'rating') {
          if (entry.itemType != 'album' ||
              await _ratingReachesAlbum(client, entry.itemId, token)) {
            await client.setRating(
              entry.itemId,
              int.parse(entry.action),
              cancelToken: token,
            );
          } else {
            // Acknowledged below: it stays on this device.
            AppLogger.info('Annotation sync: album rating kept local.');
          }
        } else if (entry.action == 'star') {
          await client.star(
            entry.itemId,
            itemType: entry.itemType,
            cancelToken: token,
          );
        } else {
          await client.unstar(
            entry.itemId,
            itemType: entry.itemType,
            cancelToken: token,
          );
        }
        gatewayErrors.remove(client);
        if (_disposed ||
            !identical(client, _sourceFor(entry.itemId)) ||
            account != await _readAccountIdentity()) {
          return;
        }
        if (!await _dao.withDispatchLease(owner, _now(), () async {
          await _dao.removeAction(entry.id);
        })) {
          return;
        }
      } on Object catch (error) {
        if (_disposed ||
            !identical(client, _sourceFor(entry.itemId)) ||
            account != await _readAccountIdentity()) {
          return;
        }
        final authentication = error is SubsonicAuthException;
        // These without a Subsonic answer are a proxy (520-530: Cloudflare)
        // whose server is away. A Retry-After is the server's own wait.
        final gateway =
            error is SubsonicGenericException &&
            const {
              502,
              503,
              504,
              520,
              521,
              522,
              523,
              524,
              530,
            }.contains(error.code) &&
            error.retryAt == null;
        final unreachable = error is SubsonicConnectionException || gateway;
        final delay = authentication
            ? StarSyncDao.authenticationRetryWait
            : Duration(
                seconds: math.min(
                  StarSyncDao.maxRetryWait.inSeconds,
                  15 * (1 << math.min(entry.attemptCount, 8)),
                ),
              );
        final now = _now();
        final asked = error is SubsonicApiException ? error.retryAt : null;
        final longRetryAfter =
            asked != null && asked.isAfter(now.add(StarSyncDao.maxRetryWait));
        if (!await _dao.withDispatchLease(
          owner,
          _now(),
          () => _dao.recordFailure(
            entry,
            errorType: authentication
                ? 'authentication'
                : unreachable
                ? 'connection'
                : longRetryAfter
                ? StarSyncDao.retryAfterFailure
                : error.runtimeType.toString(),
            retryAt: asked != null && asked.isAfter(now.add(delay))
                ? asked
                : now.add(delay),
          ),
        )) {
          return;
        }
        if (unreachable && !reported) {
          reported = true;
          _onUnreachable?.call();
        }
        // One gateway error may be that row's own; three in a row are not.
        if (authentication ||
            error is SubsonicConnectionException ||
            (gateway &&
                (gatewayErrors[client] = (gatewayErrors[client] ?? 0) + 1) >=
                    3)) {
          stopped.add(client);
        }
      } finally {
        if (identical(_cancelToken, token)) _cancelToken = null;
      }
    }
  }

  /// Whether `setRating` with this album id rates the album. The call takes any
  /// kind of id, and servers such as Airsonic number albums, songs and folders
  /// separately, so a plain number would rate an unrelated song or folder. It
  /// is the album when the server finds the album's own songs under it.
  Future<bool> _ratingReachesAlbum(
    SubsonicApiClient client,
    String albumId,
    CancelToken token,
  ) async {
    if (int.tryParse(client.rawId(albumId)) == null) return true;
    try {
      final inside = await client.getMusicDirectoryPayload(
        albumId,
        cancelToken: token,
      );
      // A subfolder means an artist's folder, even beside a loose song.
      return inside.isNotEmpty &&
          inside.every((child) => '${child['albumId']}' == albumId);
    } on SubsonicApiException catch (error) {
      // The server's own "no such folder"; anything else is asked again later.
      if (const {0, 50, 70}.contains(error.code)) return false;
      rethrow;
    }
  }

  Future<void> _scheduleNext() async {
    _timer?.cancel();
    if (_disposed) return;
    final all = await _dao.getPendingActions();
    // Remote copies are never delivered (see StarSyncDao.nextDue); they wait
    // for the starred sync's cleanup and must not keep the timer running.
    final pending = all.where(_isDeliverable).toList(growable: false);
    if (pending.length != all.length) {
      AppLogger.info(
        'Annotation sync: ${all.length - pending.length} pending remote '
        'song actions left undelivered.',
      );
    }
    if (_disposed || pending.isEmpty) return;
    final now = _now();
    final next = pending
        .map((row) => row.notBefore ?? now)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final delay = next.difference(now);
    _timer = Timer(
      delay > Duration.zero ? delay : const Duration(seconds: 30),
      _kick,
    );
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _leaseHeartbeat?.cancel();
    _cancelToken?.cancel();
    unawaited(_subscription?.cancel());
  }
}
