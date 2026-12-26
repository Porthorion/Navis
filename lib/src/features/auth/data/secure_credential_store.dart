import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Secure storage could not be read; the saved credential may still exist.
class CredentialReadException implements Exception {
  const new();

  @override
  String toString() => 'Secure credentials are temporarily unavailable.';
}

/// Secure storage could not be written, so no durable credential exists.
class CredentialWriteException implements Exception {
  const new();

  @override
  String toString() => 'Secure credentials could not be persisted.';
}

/// macOS keychain for every `FlutterSecureStorage` Navis builds. The plugin's
/// default, the data-protection keychain, needs a `keychain-access-groups`
/// entitlement that no Navis build has, so each write fails with -34018 and the
/// credential would last only for the session. The login keychain needs no
/// entitlement. `mOptions` only affects macOS.
///
/// The login keychain has no per-app access group, and the plugin maps
/// `accountName` to `kSecAttrService`. Its default service is shared by every
/// Flutter app on the Mac that uses the plugin, so Navis uses its own bundle
/// id and its keys cannot collide with or overwrite another app's.
const macOsLoginKeychain = MacOsOptions(
  usesDataProtectionKeychain: false,
  accountName: 'com.navis.app.navis',
);

/// iOS keychain for the credential `FlutterSecureStorage`s. The plugin's
/// default accessibility (`unlocked`) makes background playback on a locked
/// phone fail to read the session and scrobble keys; `first_unlock_this_device`
/// keeps that background read working after the first unlock, and the items
/// never move to another device through backups, as on Android (backup and
/// device transfer excluded). The service name is Navis's own, as on macOS.
/// `iOptions` only affects iOS.
/// No migration code: Navis has never shipped on iOS. Dev installs holding
/// `first_unlock` items still read them (the plugin falls back across
/// accessibility levels) and rewrite them as this-device on the next write.
const iosKeychain = IOSOptions(
  accessibility: KeychainAccessibility.first_unlock_this_device,
  accountName: 'com.navis.app.navis',
);

/// Whether durable credential persistence is required on the given platform.
@visibleForTesting
bool mustPersistDurableCredentialsOn({
  required bool isAndroid,
  required bool isIOS,
}) => isAndroid || isIOS;

/// Tail of the native secure-storage queue. Top-level so every credential
/// store in this engine shares it: overlapping native calls race
/// secure-storage initialization and migration.
Future<void> _nativeOperations = Future<void>.value();

/// Runs [operation] after every earlier native secure-storage operation has
/// settled. The caller gets [deadline] as an error, but the queue advances only
/// when the native call itself settles, so a stuck call is never overlapped.
/// ponytail: a permanently hung plugin makes later calls time out as
/// unavailable; the startup Restart Navis recovery covers that.
Future<T> runSerializedSecureStorage<T>(
  Future<T> Function() operation,
  Duration deadline,
) {
  final task = _nativeOperations.then((_) => operation());
  _nativeOperations = task.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {},
  );
  return task.timeout(deadline);
}

/// Keys whose delete and empty overwrite both failed. The stored value is
/// stale, so reads ignore it until a later write of the key succeeds.
/// ponytail: in memory only. If both the delete and the overwrite fail, a
/// restart can read the stale value again; persist the marker in app settings
/// if that ever matters outside ad-hoc rebuilt dev binaries.
final _unclearableKeys = <String>{};

/// Forgets cleared-key markers and the once-only warnings so tests do not
/// depend on their order.
@visibleForTesting
void resetUnclearableSecureKeys() {
  _unclearableKeys.clear();
  FlutterSecureCredentialStore._didLogSaveFallbackWarning = false;
  FlutterSecureCredentialStore._didLogReadFallbackWarning = false;
  FlutterSecureCredentialStore._didLogClearFallbackWarning = false;
}

/// Reads [key] through the serialized queue. A cleared key, or an empty value
/// (the overwrite that stands in for a delete the keychain refused), reads as
/// absent.
Future<String?> readSecureEntry(
  FlutterSecureStorage storage,
  String key,
  Duration deadline,
) async {
  if (_unclearableKeys.contains(key)) return null;
  final value = await runSerializedSecureStorage(
    () => storage.read(key: key),
    deadline,
  );
  // A clear can fail while this read waits in the queue.
  if (_unclearableKeys.contains(key) || value == null || value.isEmpty) {
    return null;
  }
  return value;
}

/// Writes [key] through the serialized queue; a successful write ends any
/// cleared marker.
Future<void> writeSecureEntry(
  FlutterSecureStorage storage,
  String key,
  String value,
  Duration deadline,
) {
  return runSerializedSecureStorage(() async {
    await storage.write(key: key, value: value);
    _unclearableKeys.remove(key);
  }, deadline);
}

/// Deletes [key]. A delete can fail where an overwrite works (-25244 on a
/// rebuilt macOS binary), so a failed delete is retried as an overwrite with an
/// empty value. If that fails too the key is marked cleared and the delete
/// error is rethrown. All steps run as one queued operation, so a save queued
/// meanwhile runs after them and is neither overwritten nor hidden.
Future<void> deleteSecureEntry(
  FlutterSecureStorage storage,
  String key,
  Duration deadline,
) {
  return runSerializedSecureStorage(() async {
    try {
      await storage.delete(key: key);
      _unclearableKeys.remove(key);
    } on Object catch (error, stackTrace) {
      try {
        await storage.write(key: key, value: '');
        _unclearableKeys.remove(key);
      } on Object {
        _unclearableKeys.add(key);
        Error.throwWithStackTrace(error, stackTrace);
      }
    }
  }, deadline);
}

/// Forgets queued native operations so a test's deliberately stuck call cannot
/// block later tests in the same isolate.
@visibleForTesting
void resetSecureStorageQueue() => _nativeOperations = Future<void>.value();

/// Secrets are kept per server profile, named by its `id_key`. The default `''`
/// is the bare profile, so a caller that forgets the key gets that one.
abstract class SecureCredentialStore {
  Future<void> savePassword(String password, {String idKey = ''});
  Future<String?> readPassword({String idKey = ''});
  Future<void> clearPassword({String idKey = ''});
}

/// URL credentials are an optional capability for password-only store adapters.
abstract interface class ServerUrlCredentialStore
    implements SecureCredentialStore {
  Future<void> saveUserInfo(String userInfo, {String idKey = ''});
  Future<String?> readUserInfo({String idKey = ''});
  Future<void> clearUserInfo({String idKey = ''});
}

class CloneDiagnosticsCredentialStore implements SecureCredentialStore {
  new(this._backing, {this._credentialPath = ''});

  final SecureCredentialStore _backing;
  final String _credentialPath;
  bool _didLoad = false;
  String? _password;
  Future<String?>? _loadFuture;

  /// Passwords of keyed profiles: memory only, never the file or [_backing].
  final _keyed = <String, String>{};

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {
    if (idKey.isNotEmpty) {
      _keyed[idKey] = password;
      return;
    }
    _didLoad = true;
    _password = password;
  }

  @override
  Future<String?> readPassword({String idKey = ''}) async {
    if (idKey.isNotEmpty) return _keyed[idKey];
    if (_didLoad) {
      return _password;
    }
    final load = _loadFuture ??= _loadPassword();
    try {
      return await load;
    } on Object {
      if (identical(_loadFuture, load)) _loadFuture = null;
      rethrow;
    }
  }

  @override
  Future<void> clearPassword({String idKey = ''}) async {
    if (idKey.isNotEmpty) {
      _keyed.remove(idKey);
      return;
    }
    _didLoad = true;
    _password = null;
    _loadFuture = null;
  }

  Future<String?> _loadPassword() async {
    final loaded = _credentialPath.isNotEmpty
        ? (await File(
            _credentialPath,
          ).readAsString()).replaceFirst(RegExp(r'\r?\n$'), '')
        : await _backing.readPassword();
    if (!_didLoad) {
      _didLoad = true;
      _password = loaded;
    }
    return _password;
  }
}

class FlutterSecureCredentialStore implements ServerUrlCredentialStore {
  new({
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(resetOnError: false),
      iOptions: iosKeychain,
      mOptions: macOsLoginKeychain,
    ),
    this.requiresDurableCredentials,
    this.storageDeadline = const Duration(seconds: 5),
  });

  // The bare profile's entries are frozen, plain strings: 1.5.x reads and
  // writes exactly these.
  static const _passwordKey = 'navis.auth.active_server.password';
  static const _userInfoKey = 'navis.auth.active_server.user_info';
  static const _maxSaveAttempts = 3;
  static const _firstSaveRetryDelay = Duration(milliseconds: 200);

  /// Secrets whose desktop save was refused, by entry name.
  static final _sessionFallbacks = <String, String>{};
  static bool _didLogSaveFallbackWarning = false;
  static bool _didLogReadFallbackWarning = false;
  static bool _didLogClearFallbackWarning = false;

  final FlutterSecureStorage _storage;

  /// Whether a save that cannot reach durable storage must fail instead of
  /// keeping the credential only in engine-local memory. Null defers to the
  /// platform: Android and iOS require durable persistence before a login may
  /// be declared, while desktop keeps the local-dev session fallback if the
  /// keychain is unavailable.
  final bool? requiresDurableCredentials;

  /// Bound for one native secure-storage operation. A stuck platform channel
  /// surfaces as unavailability instead of hanging startup forever.
  final Duration storageDeadline;

  bool get _mustPersistDurableCredentials =>
      requiresDurableCredentials ??
      mustPersistDurableCredentialsOn(
        isAndroid: Platform.isAndroid,
        isIOS: Platform.isIOS,
      );

  static String _passwordEntry(String idKey) =>
      idKey.isEmpty ? _passwordKey : 'navis.auth.profile.$idKey.password';

  static String _userInfoEntry(String idKey) =>
      idKey.isEmpty ? _userInfoKey : 'navis.auth.profile.$idKey.user_info';

  Future<String?> _readEntry(String key) =>
      readSecureEntry(_storage, key, storageDeadline);

  @override
  Future<void> savePassword(String password, {String idKey = ''}) =>
      _saveEntry(_passwordEntry(idKey), password);

  @override
  Future<String?> readPassword({String idKey = ''}) async {
    final key = _passwordEntry(idKey);
    // A refused save: what storage still holds is older than this password.
    if (_sessionFallbacks[key] case final fallback?) return fallback;
    try {
      final value = await _readEntry(key);
      return value ?? _sessionFallbacks[key];
    } on Object catch (error, stackTrace) {
      _warnReadUnavailable(error);
      if (_sessionFallbacks[key] case final fallback?) return fallback;
      Error.throwWithStackTrace(const CredentialReadException(), stackTrace);
    }
  }

  @override
  Future<void> clearPassword({String idKey = ''}) =>
      _clearEntry(_passwordEntry(idKey));

  @override
  Future<void> saveUserInfo(String userInfo, {String idKey = ''}) =>
      _saveEntry(_userInfoEntry(idKey), userInfo);

  @override
  Future<String?> readUserInfo({String idKey = ''}) async {
    final key = _userInfoEntry(idKey);
    if (_sessionFallbacks[key] case final fallback?) return fallback;
    try {
      final value = await _readEntry(key);
      return value ?? _sessionFallbacks[key];
    } on Object catch (error, stackTrace) {
      _warnReadUnavailable(error);
      // A password fallback means this profile's session has no keychain.
      if (_sessionFallbacks.containsKey(_passwordEntry(idKey)) ||
          _sessionFallbacks.containsKey(key)) {
        return _sessionFallbacks[key];
      }
      Error.throwWithStackTrace(const CredentialReadException(), stackTrace);
    }
  }

  @override
  Future<void> clearUserInfo({String idKey = ''}) =>
      _clearEntry(_userInfoEntry(idKey));

  /// Never throws, so sign-out always completes.
  Future<void> _clearEntry(String key) async {
    _sessionFallbacks.remove(key);
    try {
      await deleteSecureEntry(_storage, key, storageDeadline);
    } on Object catch (error) {
      if (!_didLogClearFallbackWarning) {
        _didLogClearFallbackWarning = true;
        AppLogger.warning(
          'Secure credential clear failed: ${error.runtimeType}.',
        );
      }
    }
  }

  Future<void> _saveEntry(String key, String value) async {
    for (var attempt = 1; ; attempt++) {
      try {
        await writeSecureEntry(_storage, key, value, storageDeadline);
        _sessionFallbacks.remove(key);
        return;
      } on Object catch (error) {
        if (attempt < _maxSaveAttempts) {
          await Future<void>.delayed(
            _firstSaveRetryDelay * (1 << (attempt - 1)),
          );
          continue;
        }
        if (_mustPersistDurableCredentials) {
          AppLogger.startup(
            StartupEvent.credentialRecovery,
            outcome: StartupOutcome.failure,
            failureType: StartupFailure.credentials,
          );
          throw const CredentialWriteException();
        }
        // Keep desktop usable when the platform keychain is unavailable by
        // falling back to in-memory session storage.
        _sessionFallbacks[key] = value;
        if (!_didLogSaveFallbackWarning) {
          _didLogSaveFallbackWarning = true;
          AppLogger.warning(
            'Secure credential save failed; using session fallback: '
            '${error.runtimeType}.',
          );
          AppLogger.startup(
            StartupEvent.credentialRecovery,
            outcome: StartupOutcome.credentialUnavailable,
            failureType: StartupFailure.credentials,
          );
        }
        return;
      }
    }
  }

  void _warnReadUnavailable(Object error) {
    if (_didLogReadFallbackWarning) {
      return;
    }
    _didLogReadFallbackWarning = true;
    AppLogger.warning('Secure credential read failed: ${error.runtimeType}.');
    AppLogger.startup(
      StartupEvent.credentialRecovery,
      outcome: StartupOutcome.credentialUnavailable,
      failureType: StartupFailure.credentials,
    );
  }
}
