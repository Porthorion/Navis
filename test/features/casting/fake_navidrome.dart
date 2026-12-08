import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:navis/src/features/auth/domain/server_fingerprint.dart';

/// A loopback stand-in for Navidrome 0.65 that answers with the redacted
/// responses recorded in `test/fixtures/navidrome_0_65` (spike 2026-12-05).
class FakeNavidrome {
  FakeNavidrome._(this._server, {this.prefix = ''});

  static const password = 'hunter2-secret';
  static const username = 'alice';
  static const jwt = 'eyJfake.jwt-seed-4242.sig';

  /// Seeded as the secrets that must never reach a log line.
  static const secrets = [password, jwt];

  static Future<FakeNavidrome> start({String prefix = ''}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeNavidrome._(server, prefix: prefix);
    server.listen(fake._handle);
    fake.base; // fix the port before any close
    return fake;
  }

  final HttpServer _server;
  final String prefix;
  final requests =
      <
        ({String method, String path, Map<String, String> headers, String body})
      >[];
  final players = <String, ({String name, String key})>{};

  /// Player id to the owning user; a missing id is [username]'s. The list
  /// answers every user's players, as it does for an admin.
  final playerOwners = <String, String>{};

  /// Player ids whose list row has no `userName`, as an older server may send.
  final playersWithoutOwner = <String>{};
  int? loginStatus; // forces a login answer (404, 302, 500)
  int? listStatus; // forces the player list answer
  int? createStatus; // forces the player create answer, nothing stored
  int? deleteStatus; // forces the player delete answer
  Duration latency = Duration.zero; // added to every answer

  /// A create is stored, then the connection drops before the answer.
  bool dropCreateResponse = false;
  int connections = 0;

  /// While set, a player create answers only after this completes;
  /// [playerCreateSeen] completes once the first create has been stored.
  Completer<void>? playerCreateGate;
  final playerCreateSeen = Completer<void>();
  var _nextId = 1;

  late final Uri base = Uri.parse('http://127.0.0.1:${_server.port}$prefix');

  Future<void> close() => _server.close(force: true);

  static String fixture(String name) =>
      File('test/fixtures/navidrome_0_65/$name.json').readAsStringSync();

  /// The `capabilities` JSON Navis stores for the recorded extension list.
  static String capabilitiesJson({String? type = 'navidrome'}) {
    final names = [
      for (final e
          in (jsonDecode(fixture('03-extensions'))['subsonic-response']
                  as Map)['openSubsonicExtensions']
              as List)
        {
          'name': (e as Map)['name'],
          'versions': ['1'],
        },
    ];
    final json = jsonEncode({'extensions': names});
    return type == null
        ? json
        : withStoredServerFingerprint(json, (
            type: type,
            serverVersion: '0.65.0 (b2debbb3)',
            openSubsonic: true,
            version: null,
            error: null,
          ));
  }

  Iterable<String> get requestPaths =>
      requests.map((r) => '${r.method} ${r.path}');

  Future<void> _handle(HttpRequest request) async {
    connections++;
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    final body = await utf8.decodeStream(request);
    final path = request.uri.path.substring(prefix.length);
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    requests.add((
      method: request.method,
      path: request.uri.hasQuery ? '$path?${request.uri.query}' : path,
      headers: headers,
      body: body,
    ));
    void reply(int status, String text) {
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(text);
      request.response.close();
    }

    final bearer = request.headers.value('x-nd-authorization');
    if (path == '/auth/login') {
      final forced = loginStatus;
      if (forced == 302) {
        request.response
          ..statusCode = 302
          ..headers.set('location', '/auth/redirected');
        return unawaited(request.response.close());
      }
      if (forced != null) return reply(forced, '{}');
      final json = jsonDecode(body) as Map;
      return json['username'] == username && json['password'] == password
          ? reply(200, fixture('02-login').replaceFirst('REDACTED', jwt))
          : reply(401, fixture('20-login-wrongpass'));
    }
    if (path.startsWith('/api/player')) {
      if (bearer != 'Bearer $jwt') return reply(401, '{}');
      if (request.method == 'POST') {
        final forcedCreate = createStatus;
        if (forcedCreate != null) return reply(forcedCreate, '{}');
        final json = jsonDecode(body) as Map;
        final key = json['apiKey'];
        if (key is! String || !RegExp(r'^nds_[0-9A-Za-z]{22}$').hasMatch(key)) {
          return reply(400, fixture('08-player-create-badkey'));
        }
        final id = 'player${_nextId++}';
        players[id] = (name: json['name'] as String, key: key);
        if (!playerCreateSeen.isCompleted) playerCreateSeen.complete();
        await playerCreateGate?.future;
        if (dropCreateResponse) {
          return unawaited(
            request.response.detachSocket().then((socket) => socket.destroy()),
          );
        }
        return reply(200, jsonEncode({'id': id}));
      }
      if (request.method == 'GET') {
        // The recorded list shape: an array of rows, never carrying the key.
        final forced = listStatus;
        if (forced != null) return reply(forced, '{}');
        // The server-side `name` filter is unverified: it is ignored here
        // and Navis must filter by prefix itself.
        return reply(
          200,
          jsonEncode([
            for (final e in players.entries)
              {
                'id': e.key,
                'name': e.value.name,
                if (!playersWithoutOwner.contains(e.key))
                  'userName': playerOwners[e.key] ?? username,
                'client': 'Navis',
                'hasApiKey': true,
              },
          ]),
        );
      }
      if (request.method == 'DELETE') {
        final forced = deleteStatus;
        if (forced != null) return reply(forced, '{}');
        final id = path.split('/').last;
        return players.remove(id) == null
            ? reply(404, '{}')
            : reply(200, fixture('17-player-delete'));
      }
    }
    if (path == '/rest/ping.view') {
      final q = request.uri.queryParameters;
      if (q.containsKey('u'))
        return reply(200, fixture('11-ping-apikey-plus-u'));
      return players.values.any((p) => p.key == q['apiKey'])
          ? reply(200, fixture('10-ping-apikey'))
          : reply(200, fixture('12-ping-unknown-key'));
    }
    reply(404, '{}');
  }
}
