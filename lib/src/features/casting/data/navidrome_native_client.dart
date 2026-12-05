import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:navis/src/api/http_client_factory.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';

/// A native-API or key-check failure. Carries a reason and an HTTP status
/// only: dart:io exceptions print the request URI, which holds the API key.
class CastApiKeyException implements Exception {
  const new(this.reason, {this.status});

  final String reason;
  final int? status;

  /// Plain-http server that is not on a private network: no credential is sent.
  bool get isInsecureHost => reason == _insecureHost;

  @override
  String toString() =>
      'CastApiKeyException($reason${status == null ? '' : ' $status'})';
}

const _insecureHost = 'insecure host';

enum ApiKeyCheck { ok, rejected, unreachable }

/// Whether [address] is loopback, RFC 1918, link-local, IPv6 ULA or
/// carrier-grade NAT (100.64.0.0/10): somewhere a plaintext password stays on
/// the user's own network.
bool isPrivateAddress(InternetAddress address) {
  var bytes = address.rawAddress;
  if (bytes.length == 16 &&
      bytes.take(10).every((b) => b == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff) {
    bytes = bytes.sublist(12); // IPv4-mapped ::ffff:a.b.c.d
  }
  if (bytes.length == 4) {
    final [a, b, ...] = bytes;
    return a == 127 ||
        a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254) ||
        (a == 100 && b >= 64 && b <= 127);
  }
  final isLoopback = bytes.take(15).every((b) => b == 0) && bytes[15] == 1;
  return isLoopback ||
      (bytes[0] & 0xfe) == 0xfc || // fc00::/7
      (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80); // fe80::/10
}

/// Navidrome's native API (`/auth/login`, `/api/player`) and the bare
/// API-key `ping`. One request per call, a fresh client each time; the JWT is
/// a caller-held value for one flow and is never stored or logged here.
class NavidromeNativeClient {
  new({
    HttpClient Function()? createClient,
    bool Function(InternetAddress)? isPrivate,
    this._timeout = const Duration(seconds: 10),
  }) : _createClient = createClient ?? createNavisHttpClient,
       _isPrivate = isPrivate ?? isPrivateAddress;

  final HttpClient Function() _createClient;
  final bool Function(InternetAddress) _isPrivate;
  final Duration _timeout;

  /// The JWT for [username]. Over plain http the peer must be private; the
  /// check runs on the connected socket before any byte is written.
  Future<String> login(Uri base, String username, String password) async {
    final reply = await _send(
      'POST',
      base,
      '/auth/login',
      json: {'username': username, 'password': password},
    );
    final token = _object(reply.body)?['token'];
    if (reply.status != 200 || token is! String || token.isEmpty) {
      throw CastApiKeyException('login failed', status: reply.status);
    }
    return token;
  }

  /// Creates the player that owns [apiKey]; returns its id.
  Future<String> createPlayer(
    Uri base,
    String jwt, {
    required String name,
    required String apiKey,
  }) async {
    final reply = await _send(
      'POST',
      base,
      '/api/player',
      jwt: jwt,
      json: {'name': name, 'client': 'Navis', 'apiKey': apiKey},
    );
    final id = _object(reply.body)?['id'];
    if (reply.status != 200 || id is! String || id.isEmpty) {
      throw CastApiKeyException('player create failed', status: reply.status);
    }
    return id;
  }

  /// Deletes the player, which revokes its key. Already gone (404) is success.
  Future<void> deletePlayer(Uri base, String jwt, String playerId) async {
    final reply = await _send(
      'DELETE',
      base,
      '/api/player/${Uri.encodeComponent(playerId)}',
      jwt: jwt,
    );
    if (reply.status != 200 && reply.status != 404) {
      throw CastApiKeyException('player delete failed', status: reply.status);
    }
  }

  /// A bare `ping` with only the key: ok, 44 (rejected) or anything else
  /// (unreachable; the key may still be fine).
  Future<ApiKeyCheck> verifyApiKey(Uri base, String apiKey) async {
    try {
      final reply = await _send(
        'GET',
        base,
        '/rest/ping.view',
        query: buildSubsonicApiKeyQuery(apiKey, '1.16.1'),
        guardPlainHttp: false,
      );
      final root = _object(reply.body)?['subsonic-response'];
      if (root is! Map<String, dynamic>) return ApiKeyCheck.unreachable;
      if (root['status'] == 'ok') return ApiKeyCheck.ok;
      final error = root['error'];
      return error is Map<String, dynamic> && error['code'] == 44
          ? ApiKeyCheck.rejected
          : ApiKeyCheck.unreachable;
    } on CastApiKeyException {
      return ApiKeyCheck.unreachable;
    }
  }

  Map<String, dynamic>? _object(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  Future<({int status, String body})> _send(
    String method,
    Uri base,
    String path, {
    String? jwt,
    Map<String, Object?>? json,
    Map<String, String> query = const {},
    bool guardPlainHttp = true,
  }) async {
    final plain = base.scheme == 'http';
    final client = _createClient();
    if (plain) {
      // An environment proxy would make the connected peer the proxy.
      client.findProxy = (_) => 'DIRECT';
    }
    client.connectionTimeout = _timeout;
    try {
      return await _exchange(
        client,
        method,
        base,
        path,
        jwt: jwt,
        json: json,
        query: query,
        guardPlainHttp: guardPlainHttp && plain,
      ).timeout(_timeout);
    } on CastApiKeyException {
      rethrow;
    } on Object {
      // Never keep the original: its text can hold the request URI.
      throw const CastApiKeyException('unreachable');
    } finally {
      client.close(force: true);
    }
  }

  Future<({int status, String body})> _exchange(
    HttpClient client,
    String method,
    Uri base,
    String path, {
    required String? jwt,
    required Map<String, Object?>? json,
    required Map<String, String> query,
    required bool guardPlainHttp,
  }) async {
    final prefix = base.path.replaceFirst(RegExp(r'/+$'), '');
    final uri = base.replace(
      path: '$prefix$path',
      queryParameters: query.isEmpty ? null : query,
      userInfo: '',
      fragment: '',
    );
    final request = await client.openUrl(method, uri);
    request.followRedirects = false;
    if (guardPlainHttp) {
      final peer = request.connectionInfo?.remoteAddress;
      if (peer == null || !_isPrivate(peer)) {
        request.abort();
        throw const CastApiKeyException(_insecureHost);
      }
    }
    if (base.userInfo.isNotEmpty) {
      // A reverse proxy's basic auth; Navidrome's own header is separate.
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64.encode(utf8.encode(Uri.decodeComponent(base.userInfo)))}',
      );
    }
    if (jwt != null) request.headers.set('X-ND-Authorization', 'Bearer $jwt');
    if (json != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(json)));
    }
    final response = await request.close();
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > 65536) break;
    }
    return (
      status: response.statusCode,
      body: utf8.decode(bytes, allowMalformed: true),
    );
  }
}
