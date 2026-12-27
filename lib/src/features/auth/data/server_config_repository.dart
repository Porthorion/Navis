import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:navis/src/api/models/server_capabilities.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/daos/server_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/domain/server_identity_url.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';

enum RetainedServerMatch { none, same, different }

class RetainedServerMismatchException implements Exception {
  const new();

  @override
  String toString() =>
      'A different retained server profile must be explicitly removed first.';
}

/// Refuses the writes of a sign-out step that ran out of time: the next session
/// may own the database by now. Call it first inside the write transaction, so
/// that it is asked under the writer lock.
void throwIfAbandoned(bool Function()? abandoned) {
  if (abandoned?.call() ?? false) {
    throw StateError('Sign-out step abandoned after its time limit.');
  }
}

class ServerConfigRepository {
  new(this._database, {required this._credentials});

  final NavisDatabase _database;
  final SecureCredentialStore _credentials;

  ServerDao get _serverDao => _database.serverDao;

  /// The last [save], so the next one starts only after it.
  Future<void> _saving = Future<void>.value();

  Stream<ServerConfigModel?> watchActiveServer() {
    return _serverDao.watchActiveServer().asyncMap(_mapRowToModel);
  }

  Future<ServerConfigModel?> getActiveServer() async {
    final row = await _serverDao.getActiveServer();
    return await _mapRowToModel(row);
  }

  Future<ServerConfigModel?> getRetainedServer() async {
    final row = await _serverDao.getRetainedServer();
    return row == null ? null : _mapRetainedRowToModel(await _migrateUrl(row));
  }

  Future<RetainedServerMatch> compareRetainedServer(
    ServerConfigModel candidate,
  ) async {
    final retained = await _serverDao.getRetainedServer();
    if (retained == null) {
      return RetainedServerMatch.none;
    }
    return _matchRetained(retained, candidate) == null
        ? RetainedServerMatch.different
        : RetainedServerMatch.same;
  }

  /// Sets, replaces or (with null) clears the second address. The identity
  /// `url` and every identity key stay as they are. This is the explicit
  /// settings action and the only path that changes the address roles: the
  /// caller's [isInternal] (the user's pick) is stored as given. Clearing
  /// stores a null address, so the flag then does not matter. Throws when
  /// [serverId] is no longer the stored profile.
  Future<void> updateAlternateAddress(
    String? url, {
    required int serverId,
    required bool isInternal,
  }) async {
    final retained = await _serverDao.getRetainedServer();
    if (retained == null || retained.id != serverId) {
      throw StateError('No server profile to update.');
    }
    final stored = _checkedAlternate(url, retained.url);
    await _serverDao.updateRetainedServer(
      retained.id,
      ServerConfigTableCompanion(
        alternateUrl: Value(stored),
        alternateIsInternal: Value(stored != null && isInternal),
      ),
    );
  }

  /// Calls run one after another: each decides from the row the one before it
  /// left, and a failing one clears the credentials.
  Future<void> save(ServerConfigModel config) {
    final run = _saving.then((_) => _save(config));
    // A failure is the caller's; it must not stop the next save.
    _saving = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _save(ServerConfigModel config) async {
    // Legacy auth sends a reversible password; never over remote plain http.
    if (config.useLegacyAuth && isInsecureRemoteHttpUrl(config.url)) {
      throw const SubsonicInsecureLegacyAuthException();
    }
    final retained = await _serverDao.getRetainedServer();
    // Reject a bad second address before anything is stored.
    _checkedAlternate(config.alternateUrl, config.url);
    final match = retained == null ? null : _matchRetained(retained, config);
    if (retained != null && match == null) {
      throw const RetainedServerMismatchException();
    }
    final uri = Uri.parse(config.url);
    final storedUrl = cleanServerUrl(config.url);
    // A re-sign-in through the second address keeps the retained identity.
    final bringsIdentity =
        retained == null ||
        canonicalServerIdentityUrl(config.url) ==
            canonicalServerIdentityUrl(retained.url);
    // ponytail: a re-sign-in through the second address cannot restore
    // user-info stored on the identity address (basic-auth proxy); the user
    // signs in through the identity address to restore it.
    final alternateUrl = retained == null
        ? _checkedAlternate(config.alternateUrl, config.url)
        : _checkedAlternate(match!.url, retained.url);
    final alternateIsInternal = retained == null
        ? alternateUrl != null && config.alternateIsInternal
        : match!.isInternal;
    final idKey = retained?.idKey ?? '';
    await _credentials.savePassword(config.password, idKey: idKey);
    try {
      if (_credentials case final ServerUrlCredentialStore store) {
        if (!bringsIdentity) {
          // The stored user-info belongs to the identity address.
        } else if (uri.userInfo.isEmpty) {
          await store.clearUserInfo(idKey: idKey);
        } else {
          await store.saveUserInfo(uri.userInfo, idKey: idKey);
        }
      } else if (uri.userInfo.isNotEmpty) {
        throw StateError('Credential store cannot retain URL credentials.');
      }
      if (retained == null) {
        await _serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            name: Value(config.name),
            url: storedUrl,
            username: config.username.trim(),
            apiVersion: config.apiVersion,
            capabilities: Value(config.capabilitiesJson),
            lastSynced: Value(config.lastSynced),
            lastFullSynced: Value(config.lastFullSyncedAt),
            isAuthenticated: const Value(true),
            alternateUrl: Value(alternateUrl),
            alternateIsInternal: Value(alternateIsInternal),
            useLegacyAuth: Value(config.useLegacyAuth),
          ),
        );
      } else {
        // One transaction: a late sign-out step runs before or after all of it.
        await _database.transaction(() async {
          // Keep-data sign-out left the sign-out fence on this server's lease.
          await _database.librarySyncDao.clearSignOutFence(retained.id);
          // Likes the old password put off for a day are due again.
          await _database.starSyncDao.releaseAuthenticationFailures();
          final updated = await _serverDao.updateRetainedServer(
            retained.id,
            ServerConfigTableCompanion(
              name: Value(config.name),
              url: Value(bringsIdentity ? storedUrl : retained.url),
              alternateUrl: Value(alternateUrl),
              alternateIsInternal: Value(alternateIsInternal),
              username: Value(config.username.trim()),
              apiVersion: Value(config.apiVersion),
              useLegacyAuth: Value(config.useLegacyAuth),
              capabilities: Value(
                _mergeCapabilities(
                  retained.capabilities,
                  config.capabilitiesJson,
                ),
              ),
              isAuthenticated: const Value(true),
            ),
          );
          // A late clear() may have been deleting the row read above.
          if (updated != 1) throw StateError('The server profile is gone.');
        });
      }
    } on Object catch (error, stackTrace) {
      try {
        await _clearCredentials(idKey: idKey);
      } on Object {
        // Keep the original persistence error as the primary failure signal.
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  // Both sign-out forms clear the credentials first: a stalled database write
  // (a busy disk) must never leave the password stored. Nothing here reads the
  // credentials back, and a failure of either half is still reported after
  // both were attempted.
  Future<void> signOutKeepData({bool Function()? abandoned}) async {
    Object? credentialError;
    StackTrace? credentialStackTrace;
    try {
      await _clearCredentials();
    } on Object catch (error, stackTrace) {
      credentialError = error;
      credentialStackTrace = stackTrace;
    }

    Object? databaseError;
    StackTrace? databaseStackTrace;
    try {
      await _database.transaction(() async {
        throwIfAbandoned(abandoned);
        final retained = await _serverDao.getRetainedServer();
        if (retained != null) {
          await _serverDao.updateRetainedServer(
            retained.id,
            ServerConfigTableCompanion(
              url: Value(cleanServerUrl(retained.url)),
              isAuthenticated: const Value(false),
            ),
          );
        }
      });
    } on Object catch (error, stackTrace) {
      databaseError = error;
      databaseStackTrace = stackTrace;
      // A stored URL that cannot be cleaned must not leave it signed in.
      await _markRetainedSignedOut(abandoned);
    }

    // The database error takes precedence, as before.
    if (databaseError != null && databaseStackTrace != null) {
      Error.throwWithStackTrace(databaseError, databaseStackTrace);
    }
    if (credentialError != null && credentialStackTrace != null) {
      Error.throwWithStackTrace(credentialError, credentialStackTrace);
    }
  }

  /// [emptyLibrary] only after a successful data reset.
  Future<void> clear({
    bool emptyLibrary = false,
    bool Function()? abandoned,
  }) async {
    Object? credentialError;
    StackTrace? credentialStackTrace;
    try {
      await _clearCredentials();
    } on Object catch (error, stackTrace) {
      credentialError = error;
      credentialStackTrace = stackTrace;
    }

    Object? serverError;
    StackTrace? serverStackTrace;
    try {
      await _database.transaction(() async {
        throwIfAbandoned(abandoned);
        await _serverDao.clearServer(emptyLibrary: emptyLibrary);
      });
    } on Object catch (error, stackTrace) {
      serverError = error;
      serverStackTrace = stackTrace;
      // A wipe that could not delete the row must not leave it signed in.
      await _markRetainedSignedOut(abandoned);
    }

    if (serverError != null && serverStackTrace != null) {
      Error.throwWithStackTrace(serverError, serverStackTrace);
    }
    if (credentialError != null && credentialStackTrace != null) {
      Error.throwWithStackTrace(credentialError, credentialStackTrace);
    }
  }

  /// The fallback after a sign-out's database write failed; that first error
  /// stays the one reported.
  Future<void> _markRetainedSignedOut(bool Function()? abandoned) async {
    try {
      await _database.transaction(() async {
        throwIfAbandoned(abandoned);
        final retained = await _serverDao.getRetainedServer();
        if (retained != null) await _serverDao.markSignedOut(retained.id);
      });
    } on Object {
      // Nothing left to try.
    }
  }

  Future<void> updateLastSynced(int serverId, DateTime value) {
    return _serverDao.updateLastSynced(serverId, value);
  }

  Future<void> updateSyncTimestamps(
    int serverId, {
    required DateTime lastSynced,
    DateTime? lastFullSyncedAt,
  }) {
    return _serverDao.updateSyncTimestamps(
      serverId,
      lastSynced: lastSynced,
      lastFullSynced: lastFullSyncedAt,
    );
  }

  Future<void> updateCapabilitiesJson(int serverId, String? value) {
    return _serverDao.updateCapabilities(serverId, value);
  }

  /// Records what the primary address identified itself as, inside the
  /// capabilities JSON (other keys kept), so a second address can be checked
  /// against it before it receives credentials. Nothing is stored unless
  /// [serverId] is still the signed-in server.
  Future<void> saveServerFingerprint(
    int serverId,
    ServerFingerprint fingerprint,
  ) {
    return _serverDao.transaction(() async {
      final row = await _serverDao.getActiveServer();
      if (row == null || row.id != serverId) return;
      await _serverDao.updateRetainedServer(
        row.id,
        ServerConfigTableCompanion(
          capabilities: Value(
            withStoredServerFingerprint(row.capabilities, fingerprint),
          ),
        ),
      );
    });
  }

  /// Replaces only the `extensions` key of the stored capabilities with
  /// [fresh] (other keys kept). An empty list never overwrites stored
  /// extensions: a server that answers without extensions is more likely
  /// degraded than downgraded. A sign-in that gets a readable empty list, or
  /// finds other server software, corrects a real removal.
  Future<void> refreshCapabilityExtensions(ServerCapabilities fresh) {
    if (fresh.extensions.isEmpty) return Future.value();
    return _serverDao.transaction(() async {
      final row = await _serverDao.getActiveServer();
      if (row == null) return;
      var root = <String, dynamic>{};
      try {
        final decoded = jsonDecode(row.capabilities ?? '');
        if (decoded is Map<String, dynamic>) root = decoded;
      } on FormatException {
        // Invalid legacy text carries no capability evidence to keep.
      }
      root['extensions'] = jsonDecode(jsonEncode(fresh.toJson()))['extensions'];
      await _serverDao.updateRetainedServer(
        row.id,
        ServerConfigTableCompanion(capabilities: Value(jsonEncode(root))),
      );
    });
  }

  Future<ServerConfigModel?> _mapRowToModel(ServerConfigTableData? row) async {
    // No signed-in server is not a reason to delete the password: sign-in
    // saves it before marking the row authenticated, so a read landing in
    // between would erase the new password. Sign-out and clear() delete it.
    if (row == null) {
      await getRetainedServer(); // Scrub even a signed-out legacy profile.
      return null;
    }

    final migratedRow = await _migrateUrl(row);
    // Before the password read, which must stay the last thing that can wait
    // for a sign-out.
    await _serverDao.loadIdKeys();
    final password = await _credentials.readPassword(idKey: row.idKey);
    if (password == null || password.isEmpty) {
      // A write outside a transaction waits for every open one, so a sign-in
      // could commit first and be signed out by it. Ask again under the lock.
      await _database.transaction(() async {
        final current = await _credentials.readPassword(idKey: row.idKey);
        if (current == null || current.isEmpty) {
          await _serverDao.markSignedOut(row.id);
        }
      });
      return null;
    }

    final userInfo = _credentials is ServerUrlCredentialStore
        ? await _credentials.readUserInfo(idKey: row.idKey)
        : null;
    return ServerConfigModel(
      id: migratedRow.id,
      name: migratedRow.name,
      url: Uri.parse(migratedRow.url)
          .replace(userInfo: userInfo ?? '')
          .toString(),
      alternateUrl: migratedRow.alternateUrl,
      alternateIsInternal: migratedRow.alternateIsInternal,
      username: migratedRow.username,
      password: password,
      apiVersion: migratedRow.apiVersion,
      useLegacyAuth:
          migratedRow.useLegacyAuth &&
          !isInsecureRemoteHttpUrl(migratedRow.url),
      capabilitiesJson: migratedRow.capabilities,
      lastSynced: migratedRow.lastSynced,
      lastFullSyncedAt: migratedRow.lastFullSynced,
    );
  }

  ServerConfigModel _mapRetainedRowToModel(ServerConfigTableData row) {
    return ServerConfigModel(
      id: row.id,
      name: row.name,
      url: row.url,
      alternateUrl: row.alternateUrl,
      alternateIsInternal: row.alternateIsInternal,
      username: row.username,
      password: '',
      apiVersion: row.apiVersion,
      useLegacyAuth: row.useLegacyAuth,
      capabilitiesJson: row.capabilities,
      lastSynced: row.lastSynced,
      lastFullSyncedAt: row.lastFullSynced,
    );
  }

  /// The second address to store when [candidate] is the retained profile
  /// (same username, and one address matches the retained identity or second
  /// address), else null. Never validates: [save] checks what it stores.
  ///
  /// The identity `url` is never replaced and the retained roles win:
  /// - the candidate includes the identity address: its other address becomes
  ///   the second address (a single-address candidate keeps the retained one).
  ///   The role is the retained flag when the retained row had a second
  ///   address, else the candidate's own flag for that address;
  /// - it matched only through the retained second address: that address and
  ///   its flag stay, and any third address the candidate brings is ignored.
  ///
  /// ponytail: a same-username candidate matching through one address only is
  /// trusted (R10, there is no server id to compare). The P2/P3 sign-in must
  /// probe both addresses before calling [save] or [updateAlternateAddress].
  ({String? url, bool isInternal})? _matchRetained(
    ServerConfigTableData retained,
    ServerConfigModel candidate,
  ) {
    if (retained.username.trim() != candidate.username.trim()) return null;
    final identity = canonicalServerIdentityUrl(retained.url);
    final retainedAlt = retained.alternateUrl == null
        ? null
        : canonicalServerIdentityUrl(retained.alternateUrl!);
    final addresses = [
      (
        url: candidate.url,
        isInternal:
            candidate.alternateUrl != null && !candidate.alternateIsInternal,
      ),
      if (candidate.alternateUrl != null)
        (
          url: candidate.alternateUrl!,
          isInternal: candidate.alternateIsInternal,
        ),
    ];
    final keys = [for (final a in addresses) canonicalServerIdentityUrl(a.url)];
    final keep = (
      url: retained.alternateUrl,
      isInternal: retained.alternateIsInternal,
    );
    if (!keys.contains(identity)) {
      return keys.contains(retainedAlt) ? keep : null;
    }
    for (var i = 0; i < addresses.length; i++) {
      if (keys[i] == identity) continue;
      return (
        url: addresses[i].url,
        isInternal: retained.alternateUrl != null
            ? retained.alternateIsInternal
            : addresses[i].isInternal,
      );
    }
    return keep;
  }

  /// The credential-free form of a second address, or null for none. Throws
  /// [ArgumentError] for a missing http(s) scheme or host, user-info (the second address has no credential
  /// slot) or an address equal to the [primary] one.
  String? _checkedAlternate(String? url, String primary) {
    final trimmed = url?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        !const {'http', 'https'}.contains(parsed.scheme) ||
        parsed.host.isEmpty) {
      throw ArgumentError.value(
        'redacted',
        'alternateUrl',
        'The second address needs an http or https scheme and a host.',
      );
    }
    if (parsed.userInfo.isNotEmpty) {
      throw ArgumentError.value(
        'redacted',
        'alternateUrl',
        'The second address cannot contain credentials.',
      );
    }
    if (canonicalServerIdentityUrl(trimmed) ==
        canonicalServerIdentityUrl(primary)) {
      throw ArgumentError.value(
        trimmed,
        'alternateUrl',
        'The second address must differ from the first.',
      );
    }
    return cleanServerUrl(trimmed).replaceFirst(RegExp(r'/+$'), '');
  }

  String? _mergeCapabilities(String? retained, String? probed) {
    if (retained == null || retained.trim().isEmpty) {
      return probed;
    }
    if (probed == null || probed.trim().isEmpty) {
      return retained;
    }
    try {
      final retainedRoot = jsonDecode(retained);
      final probedRoot = jsonDecode(probed);
      if (retainedRoot is! Map<String, dynamic> ||
          probedRoot is! Map<String, dynamic>) {
        return probed;
      }
      final before = storedServerFingerprint(retained);
      final now = storedServerFingerprint(probed);
      final otherSoftware =
          before != null && now != null && before.type != now.type;
      return jsonEncode(<String, dynamic>{
        ...probedRoot,
        // No "extensions" key: the server gave no list, the stored one stays,
        // unless other server software now answers at this address.
        if (!otherSoftware &&
            !probedRoot.containsKey('extensions') &&
            retainedRoot['extensions'] != null)
          'extensions': retainedRoot['extensions'],
        if (retainedRoot['navis'] != null) 'navis': retainedRoot['navis'],
        // A fresh probe's fingerprint wins; otherwise the stored one stays.
        if (probedRoot['serverFingerprint'] == null &&
            retainedRoot['serverFingerprint'] != null)
          'serverFingerprint': retainedRoot['serverFingerprint'],
      });
    } on FormatException {
      return probed;
    }
  }

  Future<ServerConfigTableData> _migrateUrl(ServerConfigTableData row) async {
    final uri = Uri.parse(row.url);
    final cleanUrl = cleanServerUrl(row.url);
    if (cleanUrl == row.url) return row;
    if (uri.userInfo.isNotEmpty && row.isAuthenticated) {
      if (_credentials case final ServerUrlCredentialStore store) {
        await store.saveUserInfo(uri.userInfo, idKey: row.idKey);
      } else {
        throw StateError('Credential store cannot migrate URL credentials.');
      }
    }
    await _serverDao.updateRetainedServer(
      row.id,
      ServerConfigTableCompanion(url: Value(cleanUrl)),
    );
    return row.copyWith(url: cleanUrl);
  }

  Future<void> _clearCredentials({String idKey = ''}) async {
    // Attempt both deletions even when one fails.
    await Future.wait([
      _credentials.clearPassword(idKey: idKey),
      if (_credentials case final ServerUrlCredentialStore store)
        store.clearUserInfo(idKey: idKey),
    ]);
  }
}
