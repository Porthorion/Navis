import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/utils/app_logger.dart';

/// A stored cast API key and where it came from.
class CastApiKeyEntry {
  const new({required this.key, required this.installId, this.playerId});

  final String key;

  /// The Navidrome player holding [key]; null for a key the user pasted, which
  /// Navis never created and so never revokes on the server.
  final String? playerId;

  /// Random per entry; names the server-side player `Navis cast <installId>`.
  final String installId;

  String encode() =>
      jsonEncode({'key': key, 'playerId': playerId, 'installId': installId});

  /// Null for unreadable text: a corrupt entry holds no usable key.
  static CastApiKeyEntry? tryDecode(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map<String, dynamic>) return null;
      final key = json['key'];
      final installId = json['installId'];
      final playerId = json['playerId'];
      if (key is! String ||
          key.isEmpty ||
          installId is! String ||
          (playerId != null && playerId is! String)) {
        return null;
      }
      return CastApiKeyEntry(
        key: key,
        installId: installId,
        playerId: playerId as String?,
      );
    } on FormatException {
      return null;
    }
  }
}

/// Device-local storage for cast API keys, one per server account. The id is
/// `integrationAccountScopeFor(url, username)`, so another URL or account never
/// finds the key.
abstract class CastApiKeyStore {
  /// Throws [CredentialReadException] when storage cannot be read: that must
  /// never look like "no key".
  Future<CastApiKeyEntry?> read(String serverId);
  Future<void> write(String serverId, CastApiKeyEntry entry);
  Future<void> delete(String serverId);

  /// Names of the Cast session players minted for [serverId] and not yet
  /// confirmed deleted, kept apart from [read]'s entry (and from [delete]).
  /// Throws [CredentialReadException] when storage cannot be read.
  Future<List<String>> readSessionPlayers(String serverId);

  /// Replaces the record; an empty list removes it.
  Future<void> writeSessionPlayers(String serverId, List<String> names);

  /// Deletes every stored key, whichever server it belongs to. Sign-out uses it
  /// because the server row may already be gone. [activeServerId] is deleted by
  /// name first, so it goes even when listing the other entries fails.
  Future<void> deleteAll({String? activeServerId});
}

/// Process-local storage for isolated diagnostics: clone runs never touch the
/// device credential store.
class CloneDiagnosticsCastApiKeyStore implements CastApiKeyStore {
  final _entries = <String, CastApiKeyEntry>{};
  final _sessions = <String, List<String>>{};

  @override
  Future<CastApiKeyEntry?> read(String serverId) async => _entries[serverId];

  @override
  Future<void> write(String serverId, CastApiKeyEntry entry) async {
    _entries[serverId] = entry;
  }

  @override
  Future<void> delete(String serverId) async => _entries.remove(serverId);

  @override
  Future<List<String>> readSessionPlayers(String serverId) async =>
      _sessions[serverId] ?? const [];

  @override
  Future<void> writeSessionPlayers(String serverId, List<String> names) async {
    if (names.isEmpty) {
      _sessions.remove(serverId);
    } else {
      _sessions[serverId] = List.of(names);
    }
  }

  @override
  Future<void> deleteAll({String? activeServerId}) async {
    _entries.clear();
    _sessions.clear();
  }
}

class FlutterCastApiKeyStore implements CastApiKeyStore {
  const new({
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(resetOnError: false),
      iOptions: iosKeychain,
      mOptions: macOsLoginKeychain,
    ),
    this.storageDeadline = const Duration(seconds: 5),
  });

  static const _prefix = 'navis.cast.api_key.';

  final FlutterSecureStorage _storage;
  final Duration storageDeadline;

  @override
  Future<CastApiKeyEntry?> read(String serverId) async {
    final String? text;
    try {
      text = await readSecureEntry(
        _storage,
        '$_prefix$serverId',
        storageDeadline,
      );
    } on Object catch (error) {
      AppLogger.warning('Cast key read failed: ${error.runtimeType}');
      throw const CredentialReadException();
    }
    return text == null ? null : CastApiKeyEntry.tryDecode(text);
  }

  @override
  Future<void> write(String serverId, CastApiKeyEntry entry) async {
    try {
      await writeSecureEntry(
        _storage,
        '$_prefix$serverId',
        entry.encode(),
        storageDeadline,
      );
    } on Object catch (error) {
      AppLogger.warning('Cast key save failed: ${error.runtimeType}');
      throw const CredentialWriteException();
    }
  }

  @override
  Future<void> delete(String serverId) =>
      deleteSecureEntry(_storage, '$_prefix$serverId', storageDeadline);

  /// Under [_prefix] so `deleteAll` takes it, but with a suffix no account
  /// scope id has, so [read] and [delete] never meet it.
  String _sessionKey(String serverId) => '$_prefix$serverId.session';

  @override
  Future<List<String>> readSessionPlayers(String serverId) async {
    final String? text;
    try {
      text = await readSecureEntry(
        _storage,
        _sessionKey(serverId),
        storageDeadline,
      );
    } on Object catch (error) {
      AppLogger.warning(
        'Cast session record read failed: ${error.runtimeType}',
      );
      throw const CredentialReadException();
    }
    if (text == null) return const [];
    try {
      final json = jsonDecode(text);
      return json is List ? json.whereType<String>().toList() : const [];
    } on FormatException {
      return const [];
    }
  }

  @override
  Future<void> writeSessionPlayers(String serverId, List<String> names) async {
    if (names.isEmpty) {
      await deleteSecureEntry(_storage, _sessionKey(serverId), storageDeadline);
      return;
    }
    try {
      await writeSecureEntry(
        _storage,
        _sessionKey(serverId),
        jsonEncode(names),
        storageDeadline,
      );
    } on Object catch (error) {
      AppLogger.warning(
        'Cast session record save failed: ${error.runtimeType}',
      );
      throw const CredentialWriteException();
    }
  }

  @override
  Future<void> deleteAll({String? activeServerId}) async {
    Object? failure;
    StackTrace? trace;
    Future<void> deleteNamed(String name) async {
      try {
        await deleteSecureEntry(_storage, name, storageDeadline);
      } on Object catch (error, stackTrace) {
        failure ??= error;
        trace ??= stackTrace;
      }
    }

    if (activeServerId != null) await deleteNamed('$_prefix$activeServerId');
    try {
      final all = await runSerializedSecureStorage(
        _storage.readAll,
        storageDeadline,
      );
      for (final name in all.keys.where(
        (name) => name.startsWith(_prefix) && name != '$_prefix$activeServerId',
      )) {
        await deleteNamed(name);
      }
    } on Object catch (error, stackTrace) {
      failure ??= error;
      trace ??= stackTrace;
    }
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
  }
}
