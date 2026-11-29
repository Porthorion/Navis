import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:uuid/uuid.dart';

/// Whether the Subsonic server of [url] answers [auth] within the given
/// windows. One throwaway attempt: no retry, no logging, no usage metering.
///
/// A LAN address may belong to someone else's network, so credentials never
/// go out before an unauthenticated `ping.view` has returned a
/// `subsonic-response` envelope (of [expectedType], when given). An HTML 200,
/// a foreign envelope, an auth error or any transport error mean "not this
/// address", never an authentication failure. Legacy auth is refused for a
/// remote `http` address without any request.
Future<bool> probeServerAddress(
  String url,
  SubsonicAuthConfig auth, {
  required Duration connect,
  required Duration receive,
  String? expectedType,
}) async {
  if (auth.authType == SubsonicAuthType.legacyPassword &&
      isInsecureRemoteHttpUrl(url)) {
    return false;
  }
  final dio = Dio(
    BaseOptions(
      baseUrl: normalizeServerUrl(url),
      connectTimeout: connect,
      receiveTimeout: receive,
      sendTimeout: receive,
      validateStatus: (_) => true,
      // A redirect must not carry the credentialed ping to another host.
      followRedirects: false,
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
    if (envelope == null) return false;
    final type = envelope['type'];
    if (expectedType != null && type != null && type != expectedType) {
      return false;
    }
    final authenticated = await ping(
      buildSubsonicAuthQuery(auth, const Uuid()),
    );
    return authenticated?['status'] == 'ok';
  } on Object {
    // Timeouts, refused connections, TLS failures and non-JSON bodies.
    return false;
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
