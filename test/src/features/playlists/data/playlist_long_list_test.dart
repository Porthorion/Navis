import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/expect_owned.dart';
import '../../../../helpers/test_database.dart';

/// What the server does with one write, chosen by [_Server.onWrite].
enum _Fault {
  none,
  refuse,
  notFound,
  tooMany,
  notAllowed,
  dropAnswer,
  page,

  /// A 504, or a hang-up, for a write the server applies later.
  late504,
  lateDropped,
}

typedef _Write = ({String endpoint, Map<String, List<String>> params});

/// A Subsonic server behind a proxy that refuses request lines over 8190
/// bytes, as nginx and Apache do by default.
class _Server {
  new(this._http) {
    _http.listen(_answer);
  }

  final HttpServer _http;
  final playlists = <String, ({String name, List<String> songs})>{};
  final writes = <_Write>[];
  final methods = <String>[];
  final bodies = <String>[];

  /// Songs the server answers ok to but does not add.
  final unknown = <String>{};

  /// Songs an add answers "not found" for.
  final gone = <String>{};

  /// The HTTP status of a Subsonic error answer.
  int failedStatus = HttpStatus.ok;

  /// Unlisted rows `getPlaylists` counts.
  int hidden = 0;

  /// Songs `getPlaylist` counts but does not list.
  int unlisted = 0;
  int longUrlStatus = HttpStatus.requestUriTooLong;
  int? postStatus;

  /// The proxy answers reads with 404, as Traefik does without its backend.
  bool down = false;
  bool namesCreated = true;
  bool reusesNames = false;
  _Fault Function(_Write write) onWrite = (_) => _Fault.none;
  var _nextId = 0;

  /// A late write lands after this many further requests; null holds it until
  /// [landAll].
  int? lateAfter = 1;
  final _late = <({int? left, _Write write})>[];
  void Function() beforeRead = () {};

  void landAll() {
    for (final (left: _, :write) in _late) {
      _apply(write.endpoint, write.params);
    }
    _late.clear();
  }

  void _landDue() {
    for (var i = 0; i < _late.length; i++) {
      final (:left, :write) = _late[i];
      if (left == null) continue;
      if (left == 0) {
        _apply(write.endpoint, write.params);
        _late.removeAt(i--);
      } else {
        _late[i] = (left: left - 1, write: write);
      }
    }
  }

  /// The fewest listed songs any write left [watched] with.
  String? watched;
  int shortest = 1 << 30;

  String get url => 'http://127.0.0.1:${_http.port}';

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final body = await utf8.decodeStream(request);
    Future<void> status(int code) async {
      response.statusCode = code;
      if (code == HttpStatus.movedPermanently || code == HttpStatus.seeOther) {
        response.headers.set(HttpHeaders.locationHeader, '$url/moved');
      }
      response.write('<html>refused by the proxy</html>');
      await response.close();
    }

    methods.add(request.method);
    if (request.method == 'POST') bodies.add(body);
    if (request.uri.toString().length > 8190) {
      return await status(longUrlStatus);
    }
    if (request.method == 'POST' && postStatus != null) {
      return await status(postStatus!);
    }
    final params = <String, List<String>>{...request.uri.queryParametersAll};
    if (request.method == 'POST') {
      expect(
        request.headers.contentType?.mimeType,
        'application/x-www-form-urlencoded',
      );
      // Signed in the URL: by token and salt, or by a legacy password.
      expect(params.keys, containsAll(<String>['u', 'v', 'c', 'f']));
      expect(params.keys, anyOf(contains('t'), contains('p')));
      for (final pair in body.split('&')) {
        final [key, value] = pair.split('=');
        params.putIfAbsent(key, () => []).add(Uri.decodeQueryComponent(value));
      }
    }
    final endpoint = request.uri.pathSegments.last.split('.').first;
    _landDue();
    if (endpoint == 'getPlaylist') beforeRead();
    var fault = _Fault.none;
    if (!endpoint.startsWith('get')) {
      final write = (endpoint: endpoint, params: params);
      writes.add(write);
      fault = onWrite(write);
      if (fault == _Fault.refuse) {
        return await status(HttpStatus.internalServerError);
      }
      if (fault == _Fault.tooMany) {
        response.headers.set(HttpHeaders.retryAfterHeader, '2');
        return await status(HttpStatus.tooManyRequests);
      }
      if (fault == _Fault.notFound) return await status(HttpStatus.notFound);
      if (fault == _Fault.notAllowed) {
        return await status(HttpStatus.methodNotAllowed);
      }
      if (fault == _Fault.late504 || fault == _Fault.lateDropped) {
        _late.add((left: lateAfter, write: write));
        if (fault == _Fault.late504) {
          return await status(HttpStatus.gatewayTimeout);
        }
        final socket = await response.detachSocket(writeHeaders: false);
        return socket.destroy();
      }
      // A proxy's own page with a 200: nothing reached the server.
      if (fault == _Fault.page) return await status(HttpStatus.ok);
    } else if (down) {
      return await status(HttpStatus.notFound);
    }
    final payload = _apply(endpoint, params);
    if (playlists[watched] case final row?) {
      if (row.songs.length < shortest) shortest = row.songs.length;
    }
    if (fault == _Fault.dropAnswer) {
      return await status(HttpStatus.badGateway);
    }
    if (payload['status'] == 'failed') response.statusCode = failedStatus;
    response.headers.contentType = ContentType.json;
    response.write(
      jsonEncode({
        'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...payload},
      }),
    );
    await response.close();
  }

  Map<String, dynamic> _apply(String endpoint, Map<String, List<String>> q) {
    switch (endpoint) {
      case 'getPlaylists':
        return {
          'playlists': {
            'playlist': [
              for (final MapEntry(:key, :value) in playlists.entries)
                {
                  'id': key,
                  'name': value.name,
                  'songCount': value.songs.length + hidden,
                },
            ],
          },
        };
      case 'getPlaylist':
        final id = q['id']!.single;
        final row = playlists[id];
        if (row == null) {
          return {
            'status': 'failed',
            'error': {'code': 70, 'message': 'not found'},
          };
        }
        return {'playlist': _json(id)};
      case 'createPlaylist':
        // As Navidrome does with an id it does not know.
        if (!playlists.containsKey(q['playlistId']?.single ?? '') &&
            q.containsKey('playlistId')) {
          return {
            'status': 'failed',
            'error': {'code': 70, 'message': 'not found'},
          };
        }
        final id =
            q['playlistId']?.single ??
            (reusesNames
                ? playlists.keys.firstWhere(
                    (id) => playlists[id]!.name == q['name']!.single,
                  )
                : 'srv${_nextId++}');
        playlists[id] = (
          name: q['name']?.single ?? playlists[id]!.name,
          songs: [
            for (final song in q['songId'] ?? <String>[])
              if (!unknown.contains(song)) song,
          ],
        );
        return namesCreated ? {'playlist': _json(id)} : {};
      case 'updatePlaylist':
        final id = q['playlistId']!.single;
        final row = playlists[id];
        if (row == null) break;
        if (q['songIdToAdd'] case [final song] when gone.contains(song)) {
          return {
            'status': 'failed',
            'error': {'code': 70, 'message': 'no such song'},
          };
        }
        final songs = [...row.songs];
        if (q['songIndexToRemove'] case [final index]) {
          if (int.parse(index) < songs.length) {
            songs.removeAt(int.parse(index));
          }
        }
        if (q['songIdToAdd'] case [final song] when !unknown.contains(song)) {
          songs.add(song);
        }
        playlists[id] = (name: q['name']?.single ?? row.name, songs: songs);
      case 'deletePlaylist':
        playlists.remove(q['id']!.single);
    }
    return {};
  }

  Map<String, dynamic> _json(String id) => {
    'id': id,
    'name': playlists[id]!.name,
    'songCount': playlists[id]!.songs.length + unlisted,
    'entry': [
      for (final song in playlists[id]!.songs) {'id': song, 'title': song},
    ],
  };
}

class _Sync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async => const LibrarySyncState.idle();
}

/// 300 songs with ids as long as Navidrome's.
final _songs = [for (var i = 0; i < 300; i++) 'song${'$i'.padLeft(18, '0')}'];
const _mix = PlaylistsTableData(isLocal: false, id: 'p', name: 'Mix');

void main() {
  late _Server server;
  late NavisDatabase db;
  late PlaylistActions actions;
  late bool formPost;
  late ProviderContainer container;

  /// The live connection; a new value closes the old client, as a network or
  /// address switch does.
  late ({String url, String user}) connection;

  setUp(() async {
    formPost = false;
    server = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    addTearDown(() => server._http.close(force: true));
    db = createTestDatabase();
    addTearDown(db.close);
    connection = (url: server.url, user: 'me');
    container = ProviderContainer(
      overrides: withTestDatabase(
        db,
        overrides: [
          subsonicApiProvider.overrideWith((ref) {
            // No user: signed out.
            if (connection.user.isEmpty) return null;
            final api = SubsonicApiClient(
              idKey: '',
              baseUrl: connection.url,
              identityUrl: 'http://navis.test',
              authConfig: SubsonicAuthConfig(
                username: connection.user,
                password: 'secret',
                apiVersion: '1.16.1',
              ),
              enableLogging: false,
              readSupportsFormPost: () => formPost,
            );
            ref.onDispose(() => api.close(force: false));
            return api;
          }),
          playlistSyncProvider.overrideWith((ref) async {}),
          librarySyncControllerProvider.overrideWith(_Sync.new),
        ],
      ),
    );
    addTearDown(container.dispose);
    actions = container.read(playlistActionsProvider);
    // The owner of what follows. Not id 1, so a literal cannot pass.
    await db.customStatement(
      'INSERT INTO server_config (id, url, username, api_version) '
      "VALUES (7, 'http://navis.test', 'me', '1.16.1')",
    );
    await db.libraryDao.upsertSongs([
      for (final id in _songs) SongsTableCompanion.insert(id: id, title: id),
    ]);
  });

  List<String> moved(int from, int to) {
    final ids = _songs.toList();
    ids.insert(to, ids.removeAt(from));
    return ids;
  }

  void seed() {
    server.playlists['p'] = (name: 'Mix', songs: _songs.toList());
    server.watched = 'p';
  }

  /// Switches the connection when the server has seen [count] writes.
  void switchAtWrite(int count, {String user = 'me', String? url}) {
    server.onWrite = (_) {
      if (server.writes.length == count) {
        connection = (url: url ?? server.url, user: user);
        container.invalidate(subsonicApiProvider);
      }
      return _Fault.none;
    };
  }

  /// Every song of the original list, however often, still on the server.
  void expectNothingLost(String id) =>
      expect(server.playlists[id]!.songs.toSet(), _songs.toSet());

  group('with formPost', () {
    setUp(() => formPost = true);

    test('a long list is saved, uploaded and reordered in one request each, '
        'repeats included', () async {
      final twice = [..._songs, _songs.first];
      final id = await actions.create('Queue', twice, onServer: true);
      expect(server.playlists[id]!.songs, twice);
      seed();
      await actions.reorder(_mix, _songs, 250, 3);
      expect(server.playlists['p']!.songs, moved(250, 3));
      final local = await actions.create('Dev', _songs, onServer: false);
      final result = await actions.uploadToServer(local);
      expect((result.kept, result.total), (300, 300));
      expect(server.writes, hasLength(3));
      expect(server.methods.where((method) => method == 'POST'), hasLength(3));
    });

    test('a short list stays a GET', () async {
      await actions.create('Queue', _songs.take(5).toList(), onServer: true);
      expect(server.methods, ['GET']);
    });

    test('a refused POST is tried once as the plain GET', () async {
      server.postStatus = 301;
      final ids = _songs.take(100).toList();
      final id = await actions.create('Queue', ids, onServer: true);
      expect(server.playlists[id]!.songs, ids);
      expect(server.methods, ['POST', 'GET']);
    });

    test('a legacy password stays out of the form body, and a redirected POST '
        'is not followed without it', () async {
      final api = SubsonicApiClient(
        idKey: '',
        baseUrl: server.url,
        authConfig: const SubsonicAuthConfig(
          username: 'me',
          password: 'secret',
          apiVersion: '1.16.1',
          authType: SubsonicAuthType.legacyPassword,
        ),
        enableLogging: false,
        readSupportsFormPost: () => true,
      );
      addTearDown(api.close);
      seed();
      await api.replacePlaylistSongs(playlistId: 'p', songIds: _songs);
      // dart:io would repeat a 303'd POST as a GET without its body.
      server.postStatus = HttpStatus.seeOther;
      final ids = _songs.take(100).toList();
      await api.replacePlaylistSongs(playlistId: 'p', songIds: ids);

      expect(server.methods, ['POST', 'POST', 'GET']);
      expect(server.playlists['p']!.songs, ids);
      for (final body in server.bodies) {
        expect(
          {for (final pair in body.split('&')) pair.split('=').first},
          {'playlistId', 'songId'},
        );
      }
    });

    for (final status in [301, 404, 405, 501]) {
      test('a proxy that answers POST with $status still gets the whole list '
          'saved and reordered', () async {
        server.postStatus = status;
        final id = await actions.create('Queue', _songs, onServer: true);
        expect(server.playlists[id]!.songs, _songs);
        seed();
        await actions.reorder(_mix, _songs, 290, 280);
        expect(server.playlists['p']!.songs, moved(290, 280));
      });
    }
  });

  group('without formPost', () {
    test('a direct connection still takes one GET', () async {
      final ids = _songs.take(200).toList();
      await actions.create('Queue', ids, onServer: true);
      expect(server.writes, hasLength(1));
      expect(server.methods, ['GET']);
    });

    for (final status in [400, 404, 414, 431]) {
      test('Save as Playlist works when long URLs get $status', () async {
        server.longUrlStatus = status;
        final id = await actions.create('Queue', _songs, onServer: true);
        expect(server.playlists.keys, [id]);
        expect(server.playlists[id]!.songs, _songs);
      });
    }

    test('Save as Playlist finds the playlist a server does not name '
        'in its answer', () async {
      server
        ..namesCreated = false
        ..playlists['old'] = (name: 'Queue', songs: _songs.take(2).toList());
      final id = await actions.create('Queue', _songs, onServer: true);
      expect(id, isNot('old'));
      expect(server.playlists[id]!.songs, _songs);
      expect(server.playlists['old']!.songs, hasLength(2));
    });

    for (final failure in [_Fault.refuse, _Fault.page]) {
      test('Save as Playlist that fails half-way (${failure.name}) leaves no '
          'short playlist', () async {
        server.onWrite = (write) =>
            write.params['songIdToAdd']?.single == _songs[150]
            ? failure
            : _Fault.none;
        await expectLater(
          actions.create('Queue', _songs, onServer: true),
          throwsStateError,
        );
        expect(server.playlists, isEmpty);
      });
    }

    test('repeats and their order survive a stepped save and move', () async {
      final twice = [..._songs, _songs.first, _songs.last, _songs.first];
      final id = await actions.create('Queue', twice, onServer: true);
      expect(server.playlists[id]!.songs, twice);
      server.playlists['p'] = (name: 'Mix', songs: twice.toList());
      await actions.reorder(_mix, twice, 300, 280);
      final expected = twice.toList()..insert(280, twice[300]);
      expect(server.playlists['p']!.songs, expected..removeAt(301));
    });

    test('nothing is written after signing out in the middle', () async {
      seed();
      switchAtWrite(10, user: '');
      await expectLater(
        actions.reorder(_mix, _songs, 290, 200),
        throwsA(anything),
      );
      expect(server.writes, hasLength(10));
      expectNothingLost('p');
    });

    test(
      'a failed save never deletes a playlist the server already had',
      () async {
        server
          ..reusesNames = true
          ..playlists['old'] = (name: 'Queue', songs: _songs.take(2).toList())
          ..onWrite = (write) =>
              write.params['songIdToAdd']?.single == _songs[150]
              ? _Fault.refuse
              : _Fault.none;
        await expectLater(
          actions.create('Queue', _songs, onServer: true),
          throwsA(isA<PlaylistPartlySavedException>()),
        );
        expect(server.playlists.keys, ['old']);
      },
    );

    for (final status in [200, 404]) {
      test(
        'songs the server answers "not found" for (HTTP $status) do not stop a '
        'save',
        () async {
          server
            ..failedStatus = status
            ..gone.add(_songs[200]);
          final local = await actions.create('Dev', _songs, onServer: false);
          final result = await actions.uploadToServer(local);
          expect((result.kept, result.total), (299, 300));
          expect(server.playlists.values.single.songs, hasLength(299));
        },
      );
    }

    test(
      'a song the server answers "not found" for is not dropped by a move',
      () async {
        seed();
        server.gone.add(_songs[285]);
        await expectLater(
          actions.reorder(_mix, _songs, 290, 280),
          throwsStateError,
        );
        expect(server.playlists['p']!.songs, _songs);
      },
    );

    test('Save as Playlist says so when a short playlist stays', () async {
      server.onWrite = (write) =>
          write.params['songIdToAdd']?.single == _songs[150] ||
              write.endpoint == 'deletePlaylist'
          ? _Fault.refuse
          : _Fault.none;
      await expectLater(
        actions.create('Queue', _songs, onServer: true),
        throwsA(
          isA<PlaylistPartlySavedException>()
              .having((e) => e.kept, 'kept', 150)
              .having((e) => e.total, 'total', 300),
        ),
      );
    });

    test('Save as Playlist says so when the server leaves songs out', () async {
      server.unknown.add(_songs[200]);
      await expectLater(
        actions.create('Queue', _songs, onServer: true),
        throwsA(
          isA<PlaylistPartlySavedException>().having(
            (e) => e.kept,
            'kept',
            299,
          ),
        ),
      );
      expect(
        server.playlists.values.single.songs,
        _songs.toList()..removeAt(200),
      );
    });

    test('songs a proxy answers a bare 404 for are sent again', () async {
      final tried = <String>{};
      server.onWrite = (write) {
        final song = write.params['songIdToAdd']?.single;
        final hit = song != null && _songs.indexOf(song) ~/ 5 == 20;
        return hit && tried.add(song) ? _Fault.notFound : _Fault.none;
      };
      final local = await actions.create('Dev', _songs, onServer: false);
      final result = await actions.uploadToServer(local);
      expect(tried, hasLength(5));
      expect((result.kept, result.total), (300, 300));
      expect(server.playlists.values.single.songs, _songs);
    });

    test('a proxy that answers 404 to everything from some point on is a '
        'partial save with the real count', () async {
      server.onWrite = (write) {
        if (server.writes.length > 50) server.down = true;
        return server.down ? _Fault.notFound : _Fault.none;
      };
      final error = await actions
          .create('Queue', _songs, onServer: true)
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect(
        (error! as PlaylistPartlySavedException).kept,
        server.playlists.values.single.songs.length,
      );
    });

    test('an upload read back through a bare 404 completes the same '
        'playlist later', () async {
      final local = await actions.create('Dev', _songs, onServer: false);
      server.onWrite = (write) {
        if (write.params['songIdToAdd']?.single == _songs[150]) {
          server.down = true;
        }
        return server.down ? _Fault.notFound : _Fault.none;
      };
      for (final _ in [1, 2]) {
        await expectLater(actions.uploadToServer(local), throwsException);
      }
      server
        ..down = false
        ..onWrite = (_) => _Fault.none;
      await actions.uploadToServer(local);
      expect(server.playlists.values.single.songs, _songs);
    });

    test('saving goes on after a network switch', () async {
      switchAtWrite(100);
      final id = await actions.create('Queue', _songs, onServer: true);
      expect(server.playlists[id]!.songs, _songs);
    });

    test('an upload goes on after a network switch', () async {
      switchAtWrite(100);
      final local = await actions.create('Dev', _songs, onServer: false);
      final result = await actions.uploadToServer(local);
      expect((result.kept, result.total), (300, 300));
      expect(server.playlists.values.single.songs, _songs);
    });

    test('a move goes on after a network switch', () async {
      seed();
      switchAtWrite(100);
      await actions.reorder(_mix, _songs, 250, 200);
      expect(server.playlists['p']!.songs, moved(250, 200));
      expect(server.shortest, 300);
    });

    test('nothing is written to an account switched to meanwhile', () async {
      final other = _Server(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      addTearDown(() => other._http.close(force: true));
      other.playlists['p'] = (name: 'Theirs', songs: _songs.toList());
      seed();
      switchAtWrite(10, user: 'you', url: other.url);
      await expectLater(
        actions.reorder(_mix, _songs, 290, 200),
        throwsException,
      );
      expect(other.writes, isEmpty);
      expectNothingLost('p');
    });

    test('a short create whose answer is a 502 is found again', () async {
      _Fault drop(_Write write) =>
          write.endpoint == 'createPlaylist' ? _Fault.dropAnswer : _Fault.none;
      server.onWrite = drop;
      final id = await actions.create('Queue', _songs, onServer: true);
      expect(server.playlists.keys, [id]);
      expect(server.playlists[id]!.songs, _songs);
      final local = await actions.create('Dev', _songs, onServer: false);
      final result = await actions.uploadToServer(local);
      expect(server.playlists.keys, [id, result.serverId]);
      expect(server.playlists[result.serverId]!.songs, _songs);
    });

    test('a short create that cannot be looked up is a partial save, and the '
        'next upload completes it', () async {
      server.onWrite = (_) {
        server.down = true;
        return _Fault.dropAnswer;
      };
      final partial = throwsA(
        isA<PlaylistPartlySavedException>()
            .having((e) => e.kept, 'kept', 20)
            .having((e) => e.total, 'total', 300),
      );
      final local = await actions.create('Dev', _songs, onServer: false);
      await expectLater(actions.uploadToServer(local), partial);
      server
        ..down = false
        ..onWrite = (_) => _Fault.none;
      await actions.uploadToServer(local);
      expect(server.playlists.values.single.songs, _songs);
      server.onWrite = (_) {
        server.down = true;
        return _Fault.dropAnswer;
      };
      await expectLater(
        actions.create('Queue', _songs, onServer: true),
        partial,
      );
    });

    test('a proxy that asks to wait is not asked again sooner', () async {
      final asked = <DateTime>[];
      server.onWrite = (write) {
        if (write.params['songIdToAdd']?.single != _songs[30]) {
          return _Fault.none;
        }
        asked.add(DateTime.now());
        return asked.length == 1 ? _Fault.tooMany : _Fault.none;
      };
      await actions.create('Queue', _songs, onServer: true);
      expect(
        asked[1].difference(asked[0]),
        greaterThan(const Duration(milliseconds: 1500)),
      );
    });

    test(
      'a failed rename after a full rewrite is not a partial save',
      () async {
        final local = await actions.create('Dev', _songs, onServer: false);
        server.onWrite = (write) {
          return write.params['songIdToAdd']?.single == _songs[150]
              ? _Fault.refuse
              : _Fault.none;
        };
        await expectLater(actions.uploadToServer(local), throwsException);
        await db.playlistDao.renamePlaylist(local, 'New');
        server.onWrite = (write) =>
            write.endpoint == 'updatePlaylist' &&
                write.params.containsKey('name')
            ? _Fault.refuse
            : _Fault.none;
        await expectLater(
          actions.uploadToServer(local),
          throwsA(isA<SubsonicGenericException>()),
        );
        expect(server.playlists.values.single.songs, _songs);
      },
    );

    test('an upload reaches the server whole', () async {
      final local = await actions.create('Dev', _songs, onServer: false);
      final result = await actions.uploadToServer(local);
      expect((result.kept, result.total), (300, 300));
      expect(result.deviceCopyKept, isFalse);
      expect(server.playlists.values.single.songs, _songs);
      await expectOwned(db, tables: {'songs', 'playlists'});
    });

    test('an upload cut off half-way keeps the device copy and the next save '
        'completes the same playlist', () async {
      final local = await actions.create('Dev', _songs, onServer: false);
      server.onWrite = (write) =>
          write.params['songIdToAdd']?.single == _songs[150]
          ? _Fault.refuse
          : _Fault.none;
      await expectLater(
        actions.uploadToServer(local),
        throwsA(
          isA<PlaylistPartlySavedException>()
              .having((e) => e.kept, 'kept', 150)
              .having((e) => e.total, 'total', 300),
        ),
      );
      expect([
        for (final song in await db.playlistDao.watchPlaylistSongs(local).first)
          song.id,
      ], _songs);
      server.onWrite = (_) => _Fault.none;
      final result = await actions.uploadToServer(local);
      expect((result.kept, result.total), (300, 300));
      expect(server.playlists.values.single.songs, _songs);
      expect(await db.playlistDao.watchPlaylistById(local).first, isNull);
    });

    test(
      'an upload whose first answer is lost is not taken as complete',
      () async {
        final local = await actions.create('Dev', _songs, onServer: false);
        server.namesCreated = false;
        final result = await actions.uploadToServer(local);
        expect((result.kept, result.total), (300, 300));
        expect(server.playlists.values.single.songs, _songs);
      },
    );

    test(
      'a proxy that answers and hangs up before reading the whole URL counts '
      'as a refusal',
      () async {
        final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(proxy.close);
        proxy.listen((socket) {
          var read = 0;
          socket.listen((bytes) async {
            if (read >= 8192) return;
            read += bytes.length;
            if (read < 8192) return;
            socket.write(
              'HTTP/1.1 414 URI Too Long\r\nContent-Type: text/html\r\n'
              'Content-Length: 7\r\nConnection: close\r\n\r\nrefused',
            );
            await socket.flush();
            socket.destroy();
          }, onError: (_) {});
        });
        final api = SubsonicApiClient(
          idKey: '',
          baseUrl: 'http://127.0.0.1:${proxy.port}',
          authConfig: const SubsonicAuthConfig(
            username: 'me',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        );
        addTearDown(api.close);
        final ids = [
          for (var i = 0; i < 2000; i++) 'song${'$i'.padLeft(18, '0')}',
        ];
        for (var i = 0; i < 20; i++) {
          await expectLater(
            api.replacePlaylistSongs(playlistId: 'p', songIds: ids),
            throwsA(isA<SubsonicRequestTooLongException>()),
          );
        }
      },
    );

    for (final (from, to) in [(299, 0), (0, 299), (120, 130)]) {
      test(
        'a move from $from to $to never makes the playlist shorter',
        () async {
          seed();
          await actions.reorder(_mix, _songs, from, to);
          expect(server.playlists['p']!.songs, moved(from, to));
          expect(server.shortest, 300);
        },
      );
    }

    test('answers lost on the way are not sent twice', () async {
      seed();
      var calls = 0;
      server.onWrite = (_) =>
          calls++ % 7 == 0 ? _Fault.dropAnswer : _Fault.none;
      await actions.reorder(_mix, _songs, 290, 280);
      expect(server.playlists['p']!.songs, moved(290, 280));
      expect(server.writes, hasLength(40));
    });

    test('a move that fails while adding puts the old list back', () async {
      seed();
      server.onWrite = (write) =>
          write.params['songIdToAdd']?.single == _songs[285]
          ? _Fault.refuse
          : _Fault.none;
      await expectLater(
        actions.reorder(_mix, _songs, 290, 280),
        throwsA(isA<SubsonicException>()),
      );
      expect(server.playlists['p']!.songs, _songs);
      expect(server.shortest, 300);
    });

    test('a move that fails while removing loses no song', () async {
      seed();
      server.onWrite = (write) =>
          write.params['songIndexToRemove']?.single == '285'
          ? _Fault.refuse
          : _Fault.none;
      await expectLater(
        actions.reorder(_mix, _songs, 290, 280),
        throwsA(isA<SubsonicException>()),
      );
      expectNothingLost('p');
      expect(server.shortest, 300);
    });

    test(
      'a song the server no longer takes is not dropped by a move',
      () async {
        seed();
        server.unknown.add(_songs[285]);
        await expectLater(
          actions.reorder(_mix, _songs, 290, 280),
          throwsA(isA<StateError>()),
        );
        expect(server.playlists['p']!.songs, _songs);
      },
    );

    test(
      'nothing is written when the server counts songs it does not list',
      () async {
        seed();
        server.hidden = 1;
        await expectLater(
          actions.reorder(_mix, _songs, 290, 280, dropUnavailable: true),
          throwsA(isA<SubsonicRequestTooLongException>()),
        );
        expect(server.writes, isEmpty);
      },
    );

    test('a removal that counts rows differently loses no song', () async {
      seed();
      // Another client removes the first song just before the first removal.
      var raced = false;
      server.onWrite = (write) {
        if (write.params.containsKey('songIndexToRemove') && !raced) {
          raced = true;
          server.playlists['p']!.songs.removeAt(0);
        }
        return _Fault.none;
      };
      await expectLater(
        actions.reorder(_mix, _songs, 290, 280),
        throwsA(isA<PlaylistChangedException>()),
      );
      expect(server.playlists['p']!.songs.toSet(), containsAll(_songs.skip(1)));
    });

    /// Runs [edit] and returns what it threw, if anything.
    Future<Object?> attempt(Future<Object?> edit) =>
        edit.then<Object?>((_) => null, onError: (Object error) => error);

    Future<bool> deviceCopyKept(String local) async =>
        await db.playlistDao.watchPlaylistById(local).first != null;

    /// Makes the [at]th write commit late.
    void lateWrite(int at, _Fault fault) =>
        server.onWrite = (_) =>
            server.writes.length == at ? fault : _Fault.none;

    for (final fault in [_Fault.late504, _Fault.lateDropped]) {
      test(
        'a late add (${fault.name}) during a move leaves no duplicate',
        () async {
          seed();
          server.lateAfter = 2;
          lateWrite(3, fault);
          await actions.reorder(_mix, _songs, 299, 290);
          server.landAll();
          expect(server.playlists['p']!.songs, moved(299, 290));
        },
      );

      test(
        'a late add (${fault.name}) during an upload leaves no duplicate',
        () async {
          server.lateAfter = 2;
          lateWrite(50, fault);
          final local = await actions.create('Dev', _songs, onServer: false);
          final result = await actions.uploadToServer(local);
          expect((result.kept, result.total), (300, 300));
          server.landAll();
          expect(server.playlists.values.single.songs, _songs);
          expect(await deviceCopyKept(local), isFalse);
        },
      );
    }

    test(
      'a late add that lands before the upload is read back keeps the device '
      'copy, and the next save heals it',
      () async {
        server.lateAfter = null;
        lateWrite(50, _Fault.late504);
        var full = 0;
        server.beforeRead = () {
          final songs = server.playlists.values.singleOrNull?.songs;
          // The rewrite's last read sees the exact list, the upload's does not.
          if ((songs?.length ?? 0) >= 300 && full++ == 1) server.landAll();
        };
        final local = await actions.create('Dev', _songs, onServer: false);
        expect(
          await attempt(actions.uploadToServer(local)),
          isA<PlaylistPartlySavedException>().having(
            (e) => e.kept,
            'kept',
            299,
          ),
        );
        expect(server.playlists.values.single.songs, hasLength(301));
        expect(await deviceCopyKept(local), isTrue);
        server
          ..beforeRead = () {}
          ..onWrite = (_) => _Fault.none;
        await actions.uploadToServer(local);
        expect(server.playlists.values.single.songs, _songs);
        expect(await deviceCopyKept(local), isFalse);
      },
    );

    test('a late add whose duplicate cannot be taken out is a partial save '
        'that keeps the device copy', () async {
      server.lateAfter = 2;
      server.onWrite = (write) => server.writes.length == 50
          ? _Fault.late504
          : write.params.containsKey('songIndexToRemove')
          ? _Fault.refuse
          : _Fault.none;
      final local = await actions.create('Dev', _songs, onServer: false);
      expect(
        await attempt(actions.uploadToServer(local)),
        isA<PlaylistPartlySavedException>().having((e) => e.kept, 'kept', 299),
      );
      expect(await deviceCopyKept(local), isTrue);
    });

    test('a late add that hides an unsent repeat is put in order', () async {
      final want = [..._songs, _songs[0], _songs[1], _songs[0]];
      var tries = 0;
      server.lateAfter = 2;
      // The first 20 songs go with the create, so these adds are the repeats:
      // late, sent again, and the last one never arrives.
      server.onWrite = (write) =>
          write.params['songIdToAdd']?.single == _songs[0]
          ? switch (++tries) {
              1 => _Fault.late504,
              3 => _Fault.page,
              _ => _Fault.none,
            }
          : _Fault.none;
      final local = await actions.create('Dev', want, onServer: false);
      await actions.uploadToServer(local);
      expect(server.playlists.values.single.songs, want);
    });

    // A move of 299 to 290 removes in writes 11 to 20.
    for (final (name, at) in [('first', 11), ('middle', 15), ('last', 20)]) {
      for (final fault in [_Fault.late504, _Fault.lateDropped]) {
        test('a $name removal (${fault.name}) that lands while it is read back '
            'is not sent again', () async {
          seed();
          server.lateAfter = 2;
          lateWrite(at, fault);
          await actions.reorder(_mix, _songs, 299, 290);
          server.landAll();
          expect(server.playlists['p']!.songs, moved(299, 290));
          expect(server.writes, hasLength(20));
        });

        test('a $name removal (${fault.name}) that lands after the move has '
            'failed costs no song', () async {
          seed();
          server.lateAfter = null;
          lateWrite(at, fault);
          expect(
            await attempt(actions.reorder(_mix, _songs, 299, 290)),
            isNotNull,
          );
          expect(server.writes, hasLength(at));
          expectNothingLost('p');
          server.landAll();
          expectNothingLost('p');
        });
      }
    }

    /// Runs [change] as the second pass first reads the list, after the first
    /// pass's [writes] writes.
    void betweenPasses(int writes, void Function(List<String> songs) change) {
      var reads = 0;
      server.beforeRead = () {
        if (server.writes.length == writes && ++reads == 2) {
          change(server.playlists['p']!.songs);
        }
      };
    }

    // The third song a move of 299 to 290 adds is _songs[291]. Sent twice, it
    // is there twice after the first pass, which takes 21 writes.
    for (final (name, change) in <(String, void Function(List<String>))>[
      ('adds a song', (songs) => songs.add('theirs')),
      ('adds another copy of a resent song', (songs) => songs.add(_songs[291])),
      ('removes a song', (songs) => songs.removeAt(0)),
    ]) {
      test('nothing more is written when another client $name between the '
          'passes', () async {
        seed();
        lateWrite(3, _Fault.late504);
        var theirs = <String>[];
        betweenPasses(21, (songs) {
          change(songs);
          theirs = songs.toList();
        });
        expect(
          await attempt(actions.reorder(_mix, _songs, 299, 290)),
          isA<PlaylistChangedException>(),
        );
        expect(server.writes, hasLength(21));
        expect(server.playlists['p']!.songs, theirs);
      });
    }

    test(
      'a resent song that lands between the passes is taken out too',
      () async {
        seed();
        server.onWrite = (_) {
          // The add at write 6 gets no answer and is held back.
          server.lateAfter = server.writes.length == 6 ? null : 1;
          return server.writes.length == 3 || server.writes.length == 6
              ? _Fault.late504
              : _Fault.none;
        };
        betweenPasses(22, (_) => server.landAll());
        await actions.reorder(_mix, _songs, 299, 290);
        expect(server.playlists['p']!.songs, moved(299, 290));
      },
    );

    test("a song resent after a refusal does not excuse another client's "
        'copy', () async {
      seed();
      server.onWrite = (_) {
        if (server.writes.length == 6) {
          server.playlists['p']!.songs.add(_songs[291]);
        }
        return server.writes.length == 3 ? _Fault.tooMany : _Fault.none;
      };
      expect(
        await attempt(actions.reorder(_mix, _songs, 299, 290)),
        isA<PlaylistChangedException>(),
      );
      expect(
        server.playlists['p']!.songs.where((id) => id == _songs[291]),
        hasLength(2),
      );
    });

    // The held add lands during the second pass, after its first read.
    for (final after in [24, 30, 36]) {
      test('a song that lands during the second pass fails the move ($after '
          'requests late)', () async {
        seed();
        server.onWrite = (_) {
          server.lateAfter = server.writes.length == 6 ? after : 1;
          return server.writes.length == 3 || server.writes.length == 6
              ? _Fault.late504
              : _Fault.none;
        };
        expect(
          await attempt(actions.reorder(_mix, _songs, 299, 290)),
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('holds songs twice'),
          ),
        );
        expect(server.playlists['p']!.songs, hasLength(301));
      });
    }

    test('a take-out answered with a bare 404 is sent again', () async {
      seed();
      var refused = false;
      server.onWrite = (write) {
        if (write.params['songIdToAdd']?.single == _songs[285]) {
          return _Fault.refuse;
        }
        if (write.params.containsKey('songIndexToRemove') && !refused) {
          refused = true;
          return _Fault.notFound;
        }
        return _Fault.none;
      };
      await expectLater(
        actions.reorder(_mix, _songs, 290, 280),
        throwsA(isA<SubsonicException>()),
      );
      expect(server.playlists['p']!.songs, _songs);
    });

    test("a try that was refused does not excuse another client's copy after "
        'an unclear one', () async {
      seed();
      server
        // Not seen yet by the read before the second try.
        ..lateAfter = 2
        ..onWrite = (_) {
          if (server.writes.length == 6) {
            server.playlists['p']!.songs.add(_songs[291]);
          }
          return switch (server.writes.length) {
            3 => _Fault.late504,
            4 => _Fault.tooMany,
            _ => _Fault.none,
          };
        };
      expect(
        await attempt(actions.reorder(_mix, _songs, 299, 290)),
        isA<PlaylistChangedException>(),
      );
      expect(
        server.playlists['p']!.songs.where((id) => id == _songs[291]),
        hasLength(2),
      );
    });

    test('a failed save deletes its playlist also when the server counts a '
        'song it does not list', () async {
      server.unlisted = 1;
      expect(
        await attempt(actions.create('Queue', _songs, onServer: true)),
        isA<StateError>(),
      );
      expect(server.playlists, isEmpty);
    });

    test("a failed save does not delete another client's song with the new "
        'playlist', () async {
      server.onWrite = (write) {
        if (server.writes.length == 100) {
          server.playlists.values.single.songs
            ..removeAt(0)
            ..add('theirs');
        }
        return _Fault.none;
      };
      expect(
        await attempt(actions.create('Queue', _songs, onServer: true)),
        isA<PlaylistPartlySavedException>(),
      );
      expect(server.playlists.values.single.songs, contains('theirs'));
    });

    for (final fault in [_Fault.notFound, _Fault.notAllowed, _Fault.tooMany]) {
      test('a removal answered ${fault.name} is sent again', () async {
        seed();
        lateWrite(15, fault);
        await actions.reorder(_mix, _songs, 299, 290);
        expect(server.playlists['p']!.songs, moved(299, 290));
        expect(server.writes, hasLength(21));
      });
    }

    test("another client's song survives, and the move says so", () async {
      seed();
      server.onWrite = (_) {
        if (server.writes.length == 5) {
          server.playlists['p']!.songs.add('theirs');
        }
        return _Fault.none;
      };
      expect(
        await attempt(actions.reorder(_mix, _songs, 299, 290)),
        isA<PlaylistChangedException>(),
      );
      expect(server.playlists['p']!.songs, containsAll([..._songs, 'theirs']));
    });

    test(
      "another client's song during an upload is named, not counted",
      () async {
        server.onWrite = (_) {
          if (server.writes.length == 50) {
            server.playlists.values.single.songs.add('theirs');
          }
          return _Fault.none;
        };
        final local = await actions.create('Dev', _songs, onServer: false);
        expect(
          await attempt(actions.uploadToServer(local)),
          isA<PlaylistChangedException>(),
        );
        expect(server.playlists.values.single.songs, contains('theirs'));
        expect(await deviceCopyKept(local), isTrue);
      },
    );

    test(
      "another client's song keeps a new playlist from being deleted",
      () async {
        server.onWrite = (_) {
          if (server.writes.length == 50) {
            server.playlists.values.single.songs.add('theirs');
          }
          return _Fault.none;
        };
        expect(
          await attempt(actions.create('Queue', _songs, onServer: true)),
          isA<PlaylistChangedException>(),
        );
        expect(server.playlists.values.single.songs, contains('theirs'));
      },
    );
  });
}
