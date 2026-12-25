import 'package:uuid/uuid.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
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
    required this._readClient,
    required this._readAccountIdentity,
    required this._canConnect,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final StarSyncDao _dao;
  final SubsonicApiClient? Function() _readClient;
  final Future<String?> Function() _readAccountIdentity;
  final bool Function() _canConnect;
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
    unawaited(
      flush().catchError((Object error) {
        AppLogger.warning(
          'Annotation dispatch deferred: ${error.runtimeType}.',
        );
      }),
    );
  }

  Future<void> sessionChanged() async {
    if (_disposed) return;
    _cancelToken?.cancel();
    await _dao.releaseAuthenticationFailures();
    await flush();
  }

  Future<void> flush() {
    if (_disposed) return Future<void>.value();
    return _inFlight ??= Future<void>(_drain).whenComplete(() async {
      _inFlight = null;
      await _scheduleNext();
    });
  }

  Future<void> _drain() async {
    if (_disposed || !_canConnect() || _readClient() == null) return;
    if (await _dao.nextDue(_now()) == null || _disposed) return;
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

  Future<void> _drainOwned(String owner, bool Function() stillOwned) async {
    // Bound one wake-up; a persisted remainder is picked up by the timer.
    for (
      var count = 0;
      count < 50 && !_disposed && stillOwned() && _canConnect();
      count++
    ) {
      final client = _readClient();
      final account = await _readAccountIdentity();
      if (client == null || account == null) return;
      final entry = await _dao.nextDue(_now());
      if (entry == null || _disposed) return;
      if (!await _dao.isCurrent(entry.id)) continue;
      if (!await _dao.renewDispatchLease(owner, _now())) return;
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
        if (_disposed ||
            !identical(client, _readClient()) ||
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
            !identical(client, _readClient()) ||
            account != await _readAccountIdentity()) {
          return;
        }
        final authentication = error is SubsonicAuthException;
        final delay = authentication
            ? const Duration(days: 1)
            : Duration(
                seconds: math.min(
                  3600,
                  15 * (1 << math.min(entry.attemptCount, 8)),
                ),
              );
        if (!await _dao.withDispatchLease(
          owner,
          _now(),
          () => _dao.recordFailure(
            entry,
            errorType: authentication
                ? 'authentication'
                : error.runtimeType.toString(),
            retryAt:
                error is SubsonicApiException &&
                    error.retryAt != null &&
                    error.retryAt!.isAfter(_now().add(delay))
                ? error.retryAt!
                : _now().add(delay),
          ),
        )) {
          return;
        }
        if (authentication || error is SubsonicConnectionException) return;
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
    if (int.tryParse(albumId) == null) return true;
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
    final pending = all
        .where(
          (row) =>
              row.itemType != 'song' || isServerAddressableSongId(row.itemId),
        )
        .toList(growable: false);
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
