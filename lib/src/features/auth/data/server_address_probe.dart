import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:uuid/uuid.dart';

/// Why an address did or did not answer a [checkServerAddress] probe.
enum AddressProbeStatus {
  ok,

  /// No connection, a timeout, a non-Subsonic body or any other failure.
  unreachable,

  /// The server answered and refused the credentials.
  authFailed,

  /// Legacy auth (password in the query) was refused for a remote http address.
  insecureLegacy,

  /// A Subsonic envelope that is not the one expected.
  differentServer,

  /// Not contacted: the primary address gave no fingerprint to compare with.
  unverified,
}

typedef AddressProbeOutcome = ({
  AddressProbeStatus status,
  ServerFingerprint? fingerprint,
});

/// Subsonic error codes for wrong credentials or an unsupported auth method.
const _authErrorCodes = {40, 41, 42, 44};

/// Asks the Subsonic server of [url] to answer [auth] within the given
/// windows: its [ServerFingerprint] when it does, null when it does not. One
/// throwaway attempt: no retry, no logging, no usage metering.
///
/// A LAN address may belong to someone else's network, so credentials never
/// go out before an unauthenticated `ping.view` has returned a
/// `subsonic-response` envelope whose fingerprint equals [expected] (checked
/// only when given: the primary address is the one that defines it). An HTML
/// 200, a foreign envelope, an auth error or any transport error mean "not
/// this address", never an authentication failure. A redirect is followed only
/// without [expected], as the normal client does. Legacy auth is refused for
/// a remote `http` address without any request.
Future<ServerFingerprint?> probeServerAddress(
  String url,
  SubsonicAuthConfig auth, {
  required Duration connect,
  required Duration receive,
  ServerFingerprint? expected,
}) async {
  final outcome = await checkServerAddress(
    url,
    auth,
    connect: connect,
    receive: receive,
    expected: expected,
  );
  return outcome.status == AddressProbeStatus.ok ? outcome.fingerprint : null;
}

/// [probeServerAddress] with the reason, for screens that tell the user why an
/// address was not accepted.
Future<AddressProbeOutcome> checkServerAddress(
  String url,
  SubsonicAuthConfig auth, {
  required Duration connect,
  required Duration receive,
  ServerFingerprint? expected,
}) async {
  const unreachable = (
    status: AddressProbeStatus.unreachable,
    fingerprint: null,
  );
  if (auth.authType == SubsonicAuthType.legacyPassword &&
      isInsecureRemoteHttpUrl(url)) {
    return (status: AddressProbeStatus.insecureLegacy, fingerprint: null);
  }
  final dio = Dio(
    BaseOptions(
      baseUrl: normalizeServerUrl(url),
      connectTimeout: connect,
      receiveTimeout: receive,
      sendTimeout: receive,
      validateStatus: (_) => true,
      // Another address must not pass the credentialed ping on to a host that
      // was never checked. The primary (no [expected]) defines the server, and
      // the normal client follows its redirects too.
      followRedirects: expected == null,
      headers: <String, Object>{'User-Agent': AppConstants.userAgent},
    ),
  );
  Future<Map<String, Object?>?> ping(Map<String, String> query) async {
    final response = await dio.get<Object?>(
      '/rest/ping.view',
      queryParameters: query,
    );
    if ((response.statusCode ?? 0) ~/ 100 == 3) return null;
    // Dio decodes JSON bodies itself; anything else (HTML) throws here.
    final data = response.data;
    final body = data is String ? jsonDecode(data) : data;
    final root = body is Map ? body['subsonic-response'] : null;
    return root is Map ? root.cast<String, Object?>() : null;
  }

  try {
    final envelope = await ping({
      'v': auth.apiVersion,
      'c': auth.client ?? subsonicClientName,
      'f': 'json',
    });
    if (envelope == null) return unreachable;
    final fingerprint = serverFingerprintFromEnvelope(envelope);
    if (expected != null && fingerprint != expected) {
      return (status: AddressProbeStatus.differentServer, fingerprint: null);
    }
    final authenticated = await ping(
      buildSubsonicAuthQuery(auth, const Uuid()),
    );
    if (authenticated?['status'] == 'ok') {
      return (status: AddressProbeStatus.ok, fingerprint: fingerprint);
    }
    final error = authenticated?['error'];
    final code = error is Map ? error['code'] : null;
    return _authErrorCodes.contains(code)
        ? (status: AddressProbeStatus.authFailed, fingerprint: null)
        : unreachable;
  } on Object {
    // Timeouts, refused connections, TLS failures and non-JSON bodies.
    return unreachable;
  } finally {
    dio.close(force: true);
  }
}

/// Decides which address of [config] to use right now, for callers that have
/// no live client (the headless Android worker): probes in [addressOrder] and
/// returns the first that answers, or null when none does. A single-address
/// config is returned as is, unprobed.
Future<String?> resolveReachableServerUrl(
  ServerConfigModel config, {
  required NetworkType networkType,
  bool vpn = false,
  required Future<bool> Function(String url, ServerAddressRole role) probe,
}) async {
  final order = addressOrder(config, networkType, vpn: vpn);
  if (config.alternateUrl == null) return config.url;
  for (final role in order) {
    final url = urlFor(config, role);
    if (await probe(url, role)) return url;
  }
  return null;
}
