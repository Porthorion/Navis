import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';
import 'package:navis/src/utils/app_logger.dart';

class ServerConnectionProbeResult {
  const new({
    required this.apiVersion,
    required this.useLegacyAuth,
    required this.capabilities,
  });

  final String apiVersion;
  final bool useLegacyAuth;

  /// Null when the server gave no readable list of extensions.
  final ServerCapabilities? capabilities;

  /// What a sign-in stores. Unknown leaves out the "extensions" key, so a kept
  /// account keeps its stored list.
  String get capabilitiesJson =>
      jsonEncode(capabilities?.toJson() ?? const <String, Object?>{});

  ServerConnectionProbeResult copyWith({bool? useLegacyAuth}) {
    return ServerConnectionProbeResult(
      apiVersion: apiVersion,
      useLegacyAuth: useLegacyAuth ?? this.useLegacyAuth,
      capabilities: capabilities,
    );
  }
}

abstract class ServerConnectionService {
  const new();

  Future<ServerConnectionProbeResult> probe({
    required String url,
    required String username,
    required String password,
  });

  /// One short check of a single address: reachable, refused, or another
  /// server. Used for the second address, which must never receive credentials
  /// before it matched [expected].
  Future<AddressProbeOutcome> checkAddress({
    required String url,
    required String username,
    required String password,
    required String apiVersion,
    required bool useLegacyAuth,
    required ServerAddressRole role,
    ServerFingerprint? expected,
  });
}

class SubsonicServerConnectionService extends ServerConnectionService {
  const new({this._createDio});

  final Dio Function(String url)? _createDio;

  /// Only for the first ping, which learns the server's own version. The oldest
  /// one with token sign-in: servers such as Airsonic refuse a client newer
  /// than themselves.
  static const _firstPingApiVersion = '1.13.0';

  @override
  Future<ServerConnectionProbeResult> probe({
    required String url,
    required String username,
    required String password,
  }) async {
    // A typed address that fails before it is saved must still be redacted.
    AppLogger.noteServerHosts([url]);
    try {
      return await _probeWithAuthType(
        url: url,
        username: username,
        password: password,
        authType: SubsonicAuthType.token,
      );
    } on SubsonicTokenAuthUnsupportedException {
      if (isInsecureRemoteHttpUrl(url)) {
        throw const SubsonicInsecureLegacyAuthException();
      }
      final fallback = await _probeWithAuthType(
        url: url,
        username: username,
        password: password,
        authType: SubsonicAuthType.legacyPassword,
      );
      return fallback.copyWith(useLegacyAuth: true);
    }
  }

  @override
  Future<AddressProbeOutcome> checkAddress({
    required String url,
    required String username,
    required String password,
    required String apiVersion,
    required bool useLegacyAuth,
    required ServerAddressRole role,
    ServerFingerprint? expected,
  }) {
    AppLogger.noteServerHosts([url]);
    final window = probeTimeoutsFor(role);
    return checkServerAddress(
      url,
      SubsonicAuthConfig(
        username: username,
        password: password,
        apiVersion: apiVersion,
        authType: useLegacyAuth
            ? SubsonicAuthType.legacyPassword
            : SubsonicAuthType.token,
      ),
      connect: window.connect,
      receive: window.receive,
      expected: expected,
    );
  }

  Future<ServerConnectionProbeResult> _probeWithAuthType({
    required String url,
    required String username,
    required String password,
    required SubsonicAuthType authType,
  }) async {
    final client = SubsonicApiClient(
      // Signing in: no profile yet, and no id from here is stored.
      idKey: '',
      baseUrl: url,
      dio: _createDio?.call(url),
      authConfig: SubsonicAuthConfig(
        username: username,
        password: password,
        apiVersion: _firstPingApiVersion,
        authType: authType,
      ),
    );

    final apiVersion = await client.ping();
    final useLegacyAuth = authType == SubsonicAuthType.legacyPassword;
    final capabilitiesClient = SubsonicApiClient(
      idKey: '',
      baseUrl: url,
      dio: _createDio?.call(url),
      authConfig: SubsonicAuthConfig(
        username: username,
        password: password,
        apiVersion: apiVersion,
        authType: authType,
      ),
    );

    final capabilities = await _getCapabilitiesOrUnknown(capabilitiesClient);
    return ServerConnectionProbeResult(
      apiVersion: apiVersion,
      useLegacyAuth: useLegacyAuth,
      capabilities: capabilities,
    );
  }

  /// The ping has already succeeded, so only rejected credentials (errors 40
  /// and 41) or a lost connection fail the sign-in here.
  Future<ServerCapabilities?> _getCapabilitiesOrUnknown(
    SubsonicApiClient client,
  ) async {
    try {
      return await client.getOpenSubsonicExtensions();
    } on SubsonicAuthException {
      rethrow;
    } on SubsonicTokenAuthUnsupportedException {
      rethrow;
    } on SubsonicUnreadableResponseException {
      return null;
    } on SubsonicConnectionException {
      rethrow;
    } on Object catch (error) {
      AppLogger.debug('Sign-in continues without extensions: $error');
      return null;
    }
  }
}
