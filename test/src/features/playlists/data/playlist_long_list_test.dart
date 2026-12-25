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

import '../../../../helpers/test_database.dart';

/// What the server does with one write, chosen by [_Server.onWrite].
enum _Fault { none, refuse, dropAnswer }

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

  /// Songs the server answers ok to but does not add.
  final unknown = <String>{};

  /// Songs an add answers "not found" for.
  final gone = <String>{};

  /// Unlisted rows `getPlaylists` counts.
  int hidden = 0;
  int longUrlStatus = HttpStatus.requestUriTooLong;
  int? postStatus;
  bool namesCreated = true;
  bool reusesNames = false;
  _Fault Function(_Write write) onWrite = (_) => _Fault.none;
  var _nextId = 0;

  /// The fewest listed songs any write left [watched] with.
  String? watched;
  int shortest = 1 << 30;

  String get url => 'http://127.0.0.1:${_http.port}';

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final body = await utf8.decodeStream(request);
    Future<void> status(int code) async {
      response.statusCode = code;
      if (code == HttpStatus.movedPermanently) {
        response.headers.set(HttpHeaders.locationHeader, '$url/moved');
      }
      response.write('<html>refused by the proxy</html>');
      await response.close();
    }

    methods.add(request.method);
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
      expect(params.keys, containsAll(<String>['u', 't', 's', 'v', 'c', 'f']));
      for (final pair in body.split('&')) {
        final [key, value] = pair.split('=');
        params.putIfAbsent(key, () => []).add(Uri.decodeQueryComponent(value));
      }
    }
    final endpoint = request.uri.pathSegments.last.split('.').first;
    var fault = _Fault.none;
    if (!endpoint.startsWith('get')) {
      final write = (endpoint: endpoint, params: params);
      writes.add(write);
      fault = onWrite(write);
      if (fault == _Fault.refuse) {
        return await status(HttpStatus.internalServerError);
      }
    }
    final payload = _apply(endpoint, params);
    if (playlists[watched] case final row?) {
      if (row.songs.length < shortest) shortest = row.songs.length;
    }
    if (fault == _Fault.dropAnswer) {
      return await status(HttpStatus.badGateway);
    }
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
        final row = playlists[id]!;
        if (q['songIdToAdd'] case [final song] when gone.contains(song)) {
          return {
            'status': 'failed',
            'error': {'code': 70, 'message': 'no such song'},
          };
        }
        final songs = [...row.songs];
        if (q['songIndexToRemove'] case [final index]) {
          songs.removeAt(int.parse(index));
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
    'songCount': playlists[id]!.songs.length,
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

  setUp(() async {
    formPost = false;
    server = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    addTearDown(() => server._http.close(force: true));
    db = createTestDatabase();
    addTearDown(db.close);
    final api = SubsonicApiClient(
      baseUrl: server.url,
      authConfig: const SubsonicAuthConfig(
        username: 'me',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
      readSupportsFormPost: () => formPost,
    );
    addTearDown(api.close);
    final container = ProviderContainer(
      overrides: withTestDatabase(
        db,
        overrides: [
          subsonicApiProvider.overrideWithValue(api),
          playlistSyncProvider.overrideWith((ref) async {}),
          librarySyncControllerProvider.overrideWith(_Sync.new),
        ],
      ),
    );
    addTearDown(container.dispose);
    actions = container.read(playlistActionsProvider);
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

    for (final status in [301, 405]) {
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

    test(
      'Save as Playlist that fails half-way leaves no short playlist',
      () async {
        server.onWrite = (write) =>
            write.params['songIdToAdd']?.single == _songs[150]
            ? _Fault.refuse
            : _Fault.none;
        await expectLater(
          actions.create('Queue', _songs, onServer: true),
          throwsStateError,
        );
        expect(server.playlists, isEmpty);
      },
    );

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

    test(
      'songs the server answers "not found" for do not stop a save',
      () async {
        server.gone.add(_songs[200]);
        final local = await actions.create('Dev', _songs, onServer: false);
        final result = await actions.uploadToServer(local);
        expect((result.kept, result.total), (299, 300));
        expect(server.playlists.values.single.songs, hasLength(299));
      },
    );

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

    test('an upload reaches the server whole', () async {
      final local = await actions.create('Dev', _songs, onServer: false);
      final result = await actions.uploadToServer(local);
      expect((result.kept, result.total), (300, 300));
      expect(result.deviceCopyKept, isFalse);
      expect(server.playlists.values.single.songs, _songs);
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
  });
}
