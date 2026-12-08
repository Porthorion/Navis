import 'dart:async';
import 'dart:math';

import 'package:navis/src/api/models/server_capabilities.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/casting/data/cast_api_key_store.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/utils/app_logger.dart';

/// A key minted for one Cast session. `name` is `navis-cast-<8 hex>`, the
/// recorded handle of its player; `playerId` revokes it.
final class CastSessionKey {
  const new({
    required this.serverId,
    required this.key,
    required this.playerId,
    required this.name,
  });

  final String serverId;
  final String key;
  final String playerId;
  final String name;

  /// Never prints [key]: a record would, and this ends up in log lines.
  @override
  String toString() => 'CastSessionKey($name, player $playerId)';
}

/// Provisions, verifies and revokes the OpenSubsonic API key casting uses, for
/// the active server account. Standalone: it needs no cast session.
///
/// Nothing runs at construction. The first [stateFor] or [changesFor] for a
/// server loads its state in the background and emits it. The account password
/// and the Navidrome JWT live in memory for one call and are never stored or
/// logged; the key goes to secure storage only.
class NavisCastApiKeyController implements CastApiKeyController {
  new({
    required this.readServer,
    required this._store,
    NavidromeNativeClient? client,
    Random? random,
    this.retryAfter = const Duration(seconds: 30),
    this.beforeRevokeAll,
    this.beforeRevokeTimeout = const Duration(seconds: 10),
  }) : _client = client ?? NavidromeNativeClient(),
       _random = random ?? Random.secure();

  /// The signed-in server with its password, or null.
  final Future<ServerConfigModel?> Function() readServer;
  final CastApiKeyStore _store;
  final NavidromeNativeClient _client;
  final Random _random;

  /// How long a failed automatic load waits before the next read retries it.
  final Duration retryAfter;

  /// Runs first in [revokeCastKeys]: hands a live Cast session back, which
  /// revokes its key. A failure never blocks the revoke.
  final Future<void> Function()? beforeRevokeAll;

  /// Longest [beforeRevokeAll] may take; the revoke goes on after it.
  final Duration beforeRevokeTimeout;

  final _states = <String, CastApiKeyState>{};
  final _streams = <String, StreamController<CastApiKeyState>>{};
  final _canCreate = <String, bool>{};
  final _attempted = <String>{};
  bool _disposed = false;

  /// One queue per server per store, shared by every controller over that
  /// store: the provider rebuilds the controller at sign-out, and an old
  /// instance's revoke must not race a new instance's record write.
  static final _queues = Expando<Map<String, Future<void>>>('castKeyQueues');
  Map<String, Future<void>> get _tails => _queues[_store] ??= {};

  @override
  CastApiKeyState stateFor(String serverId) {
    _ensureLoaded(serverId);
    return _states[serverId] ?? CastApiKeyState.unsupported;
  }

  @override
  Stream<CastApiKeyState> changesFor(String serverId) {
    _ensureLoaded(serverId);
    return (_streams[serverId] ??= StreamController<CastApiKeyState>.broadcast(
      sync: true,
    )).stream;
  }

  @override
  bool canCreateNavisKey(String serverId) {
    _ensureLoaded(serverId);
    return _canCreate[serverId] ?? false;
  }

  /// A renderer or the server refused the key (error 44): the stored entry
  /// stays so a revoke can still delete its player.
  void markRejected(String serverId) =>
      _set(serverId, CastApiKeyState.rejected);

  void _set(String serverId, CastApiKeyState state) {
    if (_disposed || _states[serverId] == state) return;
    _states[serverId] = state;
    _streams[serverId]?.add(state);
  }

  void _ensureLoaded(String serverId) {
    // One automatic attempt per server, even when it ends with no state
    // (signed out, other account); a create, paste, revoke or explicit
    // hydrate refreshes it. A failed load allows a retry after [retryAfter].
    if (!_disposed && _attempted.add(serverId)) unawaited(hydrate(serverId));
  }

  /// Loads [serverId]'s state from the capabilities and the stored key. A
  /// failure, including unreadable secure storage, keeps the last state: it
  /// never reads as "no key". Queued with create, paste and revoke, so a stale
  /// read never overwrites their result.
  Future<void> hydrate(String serverId) => _exclusive(serverId, () async {
    _attempted.add(serverId);
    try {
      final server = await _activeFor(serverId);
      if (server == null) return;
      if (!_supports(server)) {
        return _set(serverId, CastApiKeyState.unsupported);
      }
      final entry = await _entryFor(serverId);
      _set(
        serverId,
        entry == null
            ? CastApiKeyState.pasteRequired
            : CastApiKeyState.navisManaged,
      );
    } on Object catch (error) {
      AppLogger.warning('Cast key state load failed: ${error.runtimeType}');
      Timer(retryAfter, () => _attempted.remove(serverId));
    }
  });

  @override
  Future<void> createNavisCastKey(
    String serverId,
  ) => _exclusive(serverId, () async {
    final server = await _requireActive(serverId);
    if (!_supports(server)) return _set(serverId, CastApiKeyState.unsupported);
    if (_canCreate[serverId] != true) {
      return _set(serverId, CastApiKeyState.pasteRequired);
    }
    final existing = await _entryFor(serverId);
    final base = Uri.parse(server.url);
    // Idempotent: a working key is kept without a login.
    if (existing != null &&
        await _client.verifyApiKey(base, existing.key) == ApiKeyCheck.ok) {
      return _set(serverId, CastApiKeyState.navisManaged);
    }
    final installId = existing?.installId ?? _installId();
    final apiKey = _newKey();
    try {
      final jwt = await _client.login(base, server.username, server.password);
      final stale = existing?.playerId;
      if (stale != null) await _deleteQuietly(base, jwt, stale);
      final playerId = await _client.createPlayer(
        base,
        jwt,
        name: 'Navis cast $installId',
        apiKey: apiKey,
      );
      if (await _client.verifyApiKey(base, apiKey) != ApiKeyCheck.ok) {
        await _deleteQuietly(base, jwt, playerId);
        return _set(serverId, CastApiKeyState.pasteRequired);
      }
      // Signed out or disposed while the server calls ran: no key may outlive
      // the account, so the new player goes and nothing is stored.
      if (await _signedOutOrGone(serverId)) {
        await _deleteQuietly(base, jwt, playerId);
        return;
      }
      try {
        await _store.write(
          serverId,
          CastApiKeyEntry(
            key: apiKey,
            playerId: playerId,
            installId: installId,
          ),
        );
      } on Object {
        // No stored key means no way to use or revoke the player later.
        await _deleteQuietly(base, jwt, playerId);
        rethrow;
      }
      _set(serverId, CastApiKeyState.navisManaged);
    } on CastApiKeyException catch (error) {
      final status = error.status;
      final fallBack =
          error.isInsecureHost ||
          status == 401 ||
          status == 403 ||
          status == 404 ||
          (status != null && status >= 300 && status < 400);
      if (!fallBack) rethrow;
      _set(serverId, CastApiKeyState.pasteRequired);
    }
  });

  @override
  Future<void> pasteKey(String serverId, String key) =>
      _exclusive(serverId, () async {
        final server = await _requireActive(serverId);
        final trimmed = key.trim();
        if (trimmed.isEmpty) throw ArgumentError.value('redacted', 'key');
        final existing = await _entryFor(serverId);
        switch (await _client.verifyApiKey(Uri.parse(server.url), trimmed)) {
          case ApiKeyCheck.ok:
            if (existing?.key == trimmed) {
              return _set(serverId, CastApiKeyState.navisManaged);
            }
            // The Navis player this replaces would be orphaned; if it cannot
            // be deleted now its id stays, so a later revoke retries it.
            final oldPlayer = existing?.playerId;
            final revoked =
                oldPlayer == null || await _revokePlayer(server, oldPlayer);
            // Signed out while verifying: nothing may outlive the account.
            if (await _signedOutOrGone(serverId)) return;
            // No player id of its own: Navis did not create this key, so
            // never revokes it.
            await _store.write(
              serverId,
              CastApiKeyEntry(
                key: trimmed,
                installId: existing?.installId ?? _installId(),
                playerId: revoked ? null : oldPlayer,
              ),
            );
            _set(serverId, CastApiKeyState.navisManaged);
          case ApiKeyCheck.rejected:
            markRejected(serverId);
          case ApiKeyCheck.unreachable:
            throw const CastApiKeyException('unreachable');
        }
      });

  /// Mints the dedicated key of one Cast session, or null (unsupported, signed
  /// out, any failure). The player's name is recorded BEFORE it is created, so
  /// a player whose create answer was lost is still found by the next
  /// [sweepSessionKeys]; there is no in-memory live set, the controller is
  /// rebuilt at sign-out and account change. The key is not verified here: a
  /// bad one shows up as a receiver load failure.
  Future<CastSessionKey?> mintSessionKey(
    String serverId,
  ) => _exclusive<CastSessionKey?>(serverId, () async {
    try {
      final server = await _activeFor(serverId);
      if (server == null || _disposed || _canCreate[serverId] != true) {
        return null;
      }
      final name = '$castSessionPlayerPrefix${_installId()}';
      await _store.writeSessionPlayers(serverId, [
        ...await _store.readSessionPlayers(serverId),
        name,
      ]);
      final base = Uri.parse(server.url);
      final jwt = await _client.login(base, server.username, server.password);
      final key = _newKey();
      final playerId = await _client.createPlayer(
        base,
        jwt,
        name: name,
        apiKey: key,
      );
      if (await _signedOutOrGone(serverId)) {
        if (await _deleteQuietly(base, jwt, playerId)) {
          await _forgetSessionNames(serverId, {name});
        }
        return null;
      }
      return CastSessionKey(
        serverId: serverId,
        key: key,
        playerId: playerId,
        name: name,
      );
    } on Object catch (error) {
      AppLogger.warning('Cast session key mint failed: ${error.runtimeType}');
      return null;
    }
  });

  /// Deletes a session key's player (best effort) and drops its recorded name.
  /// Offline, or the key's account no longer the active one: the
  /// name stays recorded under that account for [sweepSessionKeys].
  Future<void> revokeSessionKey(CastSessionKey key) =>
      _exclusive<void>(key.serverId, () async {
        final server = await _activeFor(key.serverId);
        if (server == null || !await _revokePlayer(server, key.playerId)) {
          return;
        }
        await _forgetSessionNames(key.serverId, {key.name});
      });

  /// Deletes every recorded session player that exists on the server and
  /// rewrites the record with the names that could not be deleted or were
  /// skipped (another user's player, or a row without `userName`); only names
  /// absent from the server's list are dropped. False when nothing could be
  /// swept (signed out, another account active, offline, unreadable record) or
  /// a recorded name was skipped for a missing `userName`, so the caller may
  /// try again; an empty record is true with no request.
  @override
  Future<bool> sweepSessionKeys(String serverId) =>
      _exclusive<bool>(serverId, () async {
        try {
          final server = await _activeFor(serverId);
          if (server == null) return false;
          final recorded = await _store.readSessionPlayers(serverId);
          if (recorded.isEmpty) return true;
          final result = await _deletePlayers(server, recorded.contains);
          // Disposed (sign-out wiped the record) while the calls ran: a write
          // now would bring the record back.
          if (_disposed) return false;
          await _store.writeSessionPlayers(serverId, [
            for (final name in recorded)
              if (result.failed.contains(name) || result.skipped.contains(name))
                name,
          ]);
          return !recorded.any(result.unowned.contains);
        } on Object catch (error) {
          AppLogger.warning('Cast session sweep failed: ${error.runtimeType}');
          return false;
        }
      });

  /// The settings "Revoke cast keys now": hands a live Cast session back
  /// (outside the queue, as that revokes its key through it), then deletes
  /// every `navis-cast-` player on the account, other devices' included.
  /// Never touches the stored `Navis cast <installId>` key ([revokeKey] owns
  /// it). Returns how many were deleted; signed out is 0.
  @override
  Future<int> revokeCastKeys(String serverId) async {
    try {
      await beforeRevokeAll?.call().timeout(beforeRevokeTimeout);
    } on Object catch (error) {
      AppLogger.warning(
        'Cast hand-back before revoke failed: ${error.runtimeType}',
      );
    }
    return await _exclusive<int>(serverId, () async {
      final server = await _activeFor(serverId);
      if (server == null) return 0;
      final result = await _deletePlayers(server, (_) => true);
      await _forgetSessionNames(
        serverId,
        result.deleted.difference(result.failed),
      );
      return result.count;
    });
  }

  /// Deletes the server-side player of a Navis-created key (best effort, so an
  /// offline revoke still works), then the local key. A pasted key is only
  /// forgotten locally.
  @override
  Future<void> revokeKey(String serverId) => _exclusive(serverId, () async {
    final server = await _activeFor(serverId);
    CastApiKeyEntry? entry;
    try {
      entry = await _store.read(serverId);
    } on Object catch (error) {
      // Unreadable: the server player cannot be found, but the local delete
      // below must still run.
      AppLogger.warning(
        'Cast key read before revoke failed: ${error.runtimeType}',
      );
    }
    final playerId = entry?.playerId;
    if (server != null && playerId != null) {
      await _revokePlayer(server, playerId);
    }
    await _store.delete(serverId);
    _set(
      serverId,
      server != null && _supports(server)
          ? CastApiKeyState.pasteRequired
          : CastApiKeyState.unsupported,
    );
  });

  /// Deletes [playerId] on the server (best effort, so an offline revoke still
  /// works); whether it is gone.
  Future<bool> _revokePlayer(ServerConfigModel server, String playerId) async {
    try {
      final base = Uri.parse(server.url);
      final jwt = await _client.login(base, server.username, server.password);
      await _client.deletePlayer(base, jwt, playerId);
      return true;
    } on Object catch (error) {
      AppLogger.warning('Cast key server revoke failed: ${error.runtimeType}');
      return false;
    }
  }

  /// Logs in once and deletes the account's own session players whose name
  /// `accepts`: the names deleted, the names that failed, the accepted names
  /// skipped (`skipped`; `unowned` when the row had no `userName`) and how many
  /// players went. An admin's list holds every user's players; only those whose
  /// `userName` is the active account's are ever touched. Login and list
  /// errors propagate.
  Future<
    ({
      Set<String> deleted,
      Set<String> failed,
      Set<String> skipped,
      Set<String> unowned,
      int count,
    })
  >
  _deletePlayers(
    ServerConfigModel server,
    bool Function(String name) accepts,
  ) async {
    final base = Uri.parse(server.url);
    final jwt = await _client.login(base, server.username, server.password);
    final deleted = <String>{};
    final failed = <String>{};
    final skipped = <String>{};
    final unowned = <String>{};
    var count = 0;
    final owner = server.username.toLowerCase();
    for (final player in await _client.listPlayers(base, jwt)) {
      if (!accepts(player.name)) continue;
      if (player.userName.toLowerCase() != owner) {
        skipped.add(player.name);
        if (player.userName.isEmpty) unowned.add(player.name);
        continue;
      }
      try {
        await _client.deletePlayer(base, jwt, player.id);
        deleted.add(player.name);
        count++;
      } on Object catch (error) {
        AppLogger.warning('Cast player cleanup failed: ${error.runtimeType}');
        failed.add(player.name);
      }
    }
    return (
      deleted: deleted,
      failed: failed,
      skipped: skipped,
      unowned: unowned,
      count: count,
    );
  }

  /// Removes [names] from the recorded session players of [serverId].
  Future<void> _forgetSessionNames(String serverId, Set<String> names) async {
    // After dispose the record may have been wiped: never write it back.
    if (_disposed) return;
    try {
      final recorded = await _store.readSessionPlayers(serverId);
      await _store.writeSessionPlayers(serverId, [
        for (final name in recorded)
          if (!names.contains(name)) name,
      ]);
    } on Object catch (error) {
      // The sweep retries: a recorded name for a deleted player is harmless.
      AppLogger.warning(
        'Cast session record update failed: ${error.runtimeType}',
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final stream in _streams.values) {
      unawaited(stream.close());
    }
  }

  bool _supports(ServerConfigModel server) =>
      ServerCapabilities.supportsApiKeyAuthenticationIn(
        server.capabilitiesJson,
      );

  /// Disposed, signed out, another account, or the account is unreadable.
  Future<bool> _signedOutOrGone(String serverId) async {
    if (_disposed) return true;
    try {
      return await _activeFor(serverId) == null;
    } on Object {
      return true;
    }
  }

  Future<ServerConfigModel?> _activeFor(String serverId) async {
    final server = await readServer();
    if (server == null ||
        integrationAccountScopeFor(server.url, server.username) != serverId) {
      return null;
    }
    // Navidrome's native player API is what creating a key needs; other
    // key-capable servers take a pasted key only.
    _canCreate[serverId] =
        _supports(server) &&
        storedServerFingerprint(server.capabilitiesJson)?.type == 'navidrome';
    return server;
  }

  Future<ServerConfigModel> _requireActive(String serverId) async =>
      await _activeFor(serverId) ??
      (throw StateError('No signed-in server for this cast key.'));

  Future<CastApiKeyEntry?> _entryFor(String serverId) => _store.read(serverId);

  /// Whether [playerId] is gone; a failure is logged and swallowed.
  Future<bool> _deleteQuietly(Uri base, String jwt, String playerId) async {
    try {
      await _client.deletePlayer(base, jwt, playerId);
      return true;
    } on Object catch (error) {
      AppLogger.warning('Cast player cleanup failed: ${error.runtimeType}');
      return false;
    }
  }

  /// Runs [action] after the earlier action for [serverId], so a sign-out
  /// revoke never races a create.
  Future<T> _exclusive<T>(String serverId, Future<T> Function() action) {
    final run = (_tails[serverId] ?? Future<void>.value()).then(
      (_) => action(),
    );
    _tails[serverId] = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  String _installId() =>
      _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');

  /// `nds_` plus 22 base62 characters, the format Navidrome validates.
  String _newKey() {
    const alphabet =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
    return 'nds_${List.generate(22, (_) => alphabet[_random.nextInt(62)]).join()}';
  }
}
