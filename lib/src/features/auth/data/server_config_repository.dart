import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:navis/src/database/daos/server_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_identity_url.dart';
import 'package:navis/src/utils/credential_redaction.dart';

enum RetainedServerMatch { none, same, different }

class RetainedServerMismatchException implements Exception {
  const new();

  @override
  String toString() =>
      'A different retained server profile must be explicitly removed first.';
}

class ServerConfigRepository {
  new(this._database, {required this._credentials});

  final NavisDatabase _database;
  final SecureCredentialStore _credentials;

  ServerDao get _serverDao => _database.serverDao;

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
  /// `url` and every identity key stay as they are.
  Future<void> updateAlternateAddress(
    String? url, {
    required bool isInternal,
  }) async {
    final retained = await _serverDao.getRetainedServer();
    if (retained == null) {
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

  Future<void> save(ServerConfigModel config) async {
    final retained = await _serverDao.getRetainedServer();
    // Reject a bad second address before anything is stored.
    _checkedAlternate(config.alternateUrl, config.url);
    final match = retained == null ? null : _matchRetained(retained, config);
    if (retained != null && match == null) {
      throw const RetainedServerMismatchException();
    }
    final uri = Uri.parse(config.url);
    final storedUrl = _cleanUrl(config.url);
    // A re-sign-in through the second address keeps the retained identity.
    final bringsIdentity =
        retained == null ||
        canonicalServerIdentityUrl(config.url) ==
            canonicalServerIdentityUrl(retained.url);
    final alternateUrl = retained == null
        ? _checkedAlternate(config.alternateUrl, config.url)
        : match!.url;
    final alternateIsInternal = retained == null
        ? alternateUrl != null && config.alternateIsInternal
        : match!.isInternal;
    await _credentials.savePassword(config.password);
    try {
      if (_credentials case final ServerUrlCredentialStore store) {
        if (!bringsIdentity) {
          // The stored user-info belongs to the identity address.
        } else if (uri.userInfo.isEmpty) {
          await store.clearUserInfo();
        } else {
          await store.saveUserInfo(uri.userInfo);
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
          ),
        );
      } else {
        // Keep-data sign-out left the sign-out fence on this server's lease.
        await _database.librarySyncDao.clearSignOutFence(retained.id);
        await _serverDao.updateRetainedServer(
          retained.id,
          ServerConfigTableCompanion(
            name: Value(config.name),
            url: Value(bringsIdentity ? storedUrl : retained.url),
            alternateUrl: Value(alternateUrl),
            alternateIsInternal: Value(alternateIsInternal),
            username: Value(config.username.trim()),
            apiVersion: Value(config.apiVersion),
            capabilities: Value(
              _mergeCapabilities(
                retained.capabilities,
                config.capabilitiesJson,
              ),
            ),
            isAuthenticated: const Value(true),
          ),
        );
      }
    } on Object catch (error, stackTrace) {
      try {
        await _clearCredentials();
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
  Future<void> signOutKeepData() async {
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
      final retained = await _serverDao.getRetainedServer();
      if (retained != null) {
        await _serverDao.updateRetainedServer(
          retained.id,
          ServerConfigTableCompanion(
            url: Value(
              credentialFreeUri(Uri.parse(retained.url))
                  .toString()
                  .replaceFirst(RegExp(r'\?(?=#|$)'), ''),
            ),
            isAuthenticated: const Value(false),
          ),
        );
      }
    } on Object catch (error, stackTrace) {
      databaseError = error;
      databaseStackTrace = stackTrace;
    }

    // The database error takes precedence, as before.
    if (databaseError != null && databaseStackTrace != null) {
      Error.throwWithStackTrace(databaseError, databaseStackTrace);
    }
    if (credentialError != null && credentialStackTrace != null) {
      Error.throwWithStackTrace(credentialError, credentialStackTrace);
    }
  }

  Future<void> clear() async {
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
      await _serverDao.clearServer();
    } on Object catch (error, stackTrace) {
      serverError = error;
      serverStackTrace = stackTrace;
    }

    if (serverError != null && serverStackTrace != null) {
      Error.throwWithStackTrace(serverError, serverStackTrace);
    }
    if (credentialError != null && credentialStackTrace != null) {
      Error.throwWithStackTrace(credentialError, credentialStackTrace);
    }
  }

  Future<void> updateLastSynced(DateTime value) {
    return _serverDao.updateLastSynced(value);
  }

  Future<void> updateSyncTimestamps({
    required DateTime lastSynced,
    DateTime? lastFullSyncedAt,
  }) {
    return _serverDao.updateSyncTimestamps(
      lastSynced: lastSynced,
      lastFullSynced: lastFullSyncedAt,
    );
  }

  Future<void> updateCapabilitiesJson(String? value) {
    return _serverDao.updateCapabilities(value);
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
    final password = await _credentials.readPassword();
    if (password == null || password.isEmpty) {
      await _serverDao.markSignedOut();
      return null;
    }

    final userInfo = _credentials is ServerUrlCredentialStore
        ? await _credentials.readUserInfo()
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
      capabilitiesJson: row.capabilities,
      lastSynced: row.lastSynced,
      lastFullSyncedAt: row.lastFullSynced,
    );
  }

  /// The second address to store when [candidate] is the retained profile
  /// (same username, and one address matches the retained identity or second
  /// address), else null. The identity `url` is never replaced; a candidate
  /// with two addresses replaces the non-identity address with the one it
  /// brings (preferring an address the profile does not have yet), and a
  /// single-address candidate leaves the retained second address alone.
  ({String? url, bool isInternal})? _matchRetained(
    ServerConfigTableData retained,
    ServerConfigModel candidate,
  ) {
    if (retained.username.trim() != candidate.username.trim()) return null;
    final identity = canonicalServerIdentityUrl(retained.url);
    final retainedAlt = retained.alternateUrl == null
        ? null
        : canonicalServerIdentityUrl(retained.alternateUrl!);
    final candidates = [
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
    final keys = [
      for (final c in candidates) canonicalServerIdentityUrl(c.url),
    ];
    if (!keys.any((k) => k == identity || k == retainedAlt)) return null;
    final brought = [
      for (var i = 0; i < candidates.length; i++)
        if (keys[i] != identity) (candidates[i], keys[i]),
    ];
    if (candidates.length == 1 || brought.isEmpty) {
      return (
        url: retained.alternateUrl,
        isInternal: retained.alternateIsInternal,
      );
    }
    final pick = brought
        .firstWhere((e) => e.$2 != retainedAlt, orElse: () => brought.first)
        .$1;
    return (
      url: _checkedAlternate(pick.url, retained.url),
      isInternal: pick.isInternal,
    );
  }

  String _cleanUrl(String url) =>
      credentialFreeUri(Uri.parse(url))
          .toString()
          .replaceFirst(RegExp(r'\?(?=#|$)'), '');

  /// The credential-free form of a second address, or null for none. Throws
  /// [ArgumentError] for user-info (the second address has no credential
  /// slot) or an address equal to the [primary] one.
  String? _checkedAlternate(String? url, String primary) {
    final trimmed = url?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (Uri.parse(trimmed).userInfo.isNotEmpty) {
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
    return _cleanUrl(trimmed).replaceFirst(RegExp(r'/+$'), '');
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
      return jsonEncode(<String, dynamic>{
        ...probedRoot,
        if (retainedRoot['navis'] != null) 'navis': retainedRoot['navis'],
      });
    } on FormatException {
      return probed;
    }
  }

  Future<ServerConfigTableData> _migrateUrl(ServerConfigTableData row) async {
    final uri = Uri.parse(row.url);
    final cleanUrl = credentialFreeUri(uri)
        .toString()
        .replaceFirst(RegExp(r'\?(?=#|$)'), '');
    if (cleanUrl == row.url) return row;
    if (uri.userInfo.isNotEmpty && row.isAuthenticated) {
      if (_credentials case final ServerUrlCredentialStore store) {
        await store.saveUserInfo(uri.userInfo);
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

  Future<void> _clearCredentials() async {
    // Attempt both deletions even when one fails.
    await Future.wait([
      _credentials.clearPassword(),
      if (_credentials case final ServerUrlCredentialStore store)
        store.clearUserInfo(),
    ]);
  }
}
