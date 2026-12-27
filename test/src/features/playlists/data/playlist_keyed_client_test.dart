import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/data/recommendation_service.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/test_database.dart';
import '../../../../support/subsonic_answers.dart';

/// A real keyed client: the app's ids are full, the server's are raw.
const _key = 'abcd2345';
String _full(String raw) => '$raw~$_key';

/// Long enough that 30 of them do not fit one request, and 20 do.
final _long = [for (var i = 0; i < 30; i++) 'song$i'.padRight(60, 'x')];

class _Sync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async => state;
}

/// A server with playlists, which knows raw ids only.
class _Server {
  final names = <String, String>{};
  final songs = <String, List<String>>{};

  /// Adding this song is refused.
  String? refused;
  final added = <String>[];
  int deleted = 0;

  Map<String, Object?> _header(String id) => {
    'id': id,
    'name': names[id],
    'songCount': songs[id]!.length,
  };

  (int, String) answer(RequestOptions request) {
    final query = request.queryParameters;
    List<String> list(String name) => switch (query[name]) {
      final List<Object?> values => [for (final value in values) '$value'],
      null => const [],
      final Object value => ['$value'],
    };
    for (final name in ['id', 'playlistId', 'songId', 'songIdToAdd']) {
      expect(list(name).join(), isNot(contains('~')), reason: name);
    }
    String reply(String field, Object value) =>
        ok(',"$field":${jsonEncode(value)}');
    switch (request.path.split('/').last) {
      case 'getPlaylists.view':
        return (
          200,
          reply('playlists', {'playlist': names.keys.map(_header).toList()}),
        );
      case 'getPlaylist.view':
        final id = query['id'] as String;
        return (
          200,
          reply('playlist', {
            ..._header(id),
            'entry': [
              for (final song in songs[id]!) {'id': song, 'title': 'T'},
            ],
          }),
        );
      case 'createPlaylist.view':
        final sent = list('songId');
        if (sent.length > 20) return (414, '');
        final id = query['playlistId'] as String? ?? 'p${names.length}';
        names[id] = query['name'] as String? ?? names[id]!;
        songs[id] = sent;
        return (200, reply('playlist', _header(id)));
      case 'updatePlaylist.view':
        final id = query['playlistId'] as String;
        for (final song in list('songIdToAdd')) {
          if (song == refused) return (200, failed(0));
          added.add(song);
          songs[id]!.add(song);
        }
        for (final at in list('songIndexToRemove')) {
          songs[id]!.removeAt(int.parse(at));
        }
        return (200, ok(''));
      case 'deletePlaylist.view':
        deleted++;
        names.remove(query['id']);
        songs.remove(query['id']);
        return (200, ok(''));
      case 'getSong.view':
        return (200, reply('song', {'id': '12', 'title': 'Seed'}));
      case 'getSimilarSongs2.view':
        return (
          200,
          reply('similarSongs2', {
            'song': [
              {'id': 'ext-12', 'title': 'Seed'},
              {'id': '13', 'title': 'Next'},
            ],
          }),
        );
    }
    return (200, ok(''));
  }
}

void main() {
  late _Server server;
  late SubsonicApiClient client;
  late NavisDatabase db;
  late ProviderContainer container;

  setUp(() {
    server = _Server();
    (client, _) = clientFor(
      const [],
      idKey: _key,
      knownIdKeys: {_key, 'other234'},
      respond: server.answer,
    );
    db = createTestDatabase();
    container = ProviderContainer(
      overrides: [
        ...withTestDatabase(db),
        subsonicApiProvider.overrideWithValue(client),
        librarySyncControllerProvider.overrideWith(_Sync.new),
        playlistSyncProvider.overrideWith((ref) async {}),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  PlaylistActions actions() => container.read(playlistActionsProvider);

  PlaylistsTableData mine(String raw) =>
      PlaylistsTableData(isLocal: false, id: _full(raw), name: 'M');

  Future<String> devicePlaylist(List<String> ids) async {
    await db.libraryDao.upsertSongs([
      for (final id in ids) SongsTableCompanion.insert(id: id, title: id),
    ]);
    return await actions().create('M', ids, onServer: false);
  }

  test('a long list is created in steps under its full ids', () async {
    final id = await actions().create(
      'M',
      _long.map(_full).toList(),
      onServer: true,
    );

    expect(id, _full('p0'));
    expect(server.songs['p0'], _long);
  });

  test('a create in steps that fails is deleted again', () async {
    server.refused = _long[25];

    await expectLater(
      actions().create('M', _long.map(_full).toList(), onServer: true),
      throwsA(isA<StateError>()),
    );

    expect(server.deleted, 1);
    expect(server.songs, isEmpty);
  });

  test('a song already there is not sent again', () async {
    server
      ..names['p0'] = 'M'
      ..songs['p0'] = ['1'];

    final result = await actions().addSongs(mine('p0'), [
      _full('1'),
      _full('2'),
    ]);

    expect(result, (added: 1, alreadyThere: 1, failed: 0));
    expect(server.added, ['2']);
  });

  test('one of two equal songs is removed', () async {
    server
      ..names['p0'] = 'M'
      ..songs['p0'] = ['1', '2', '2'];

    await actions().removeAt(
      mine('p0'),
      songId: _full('2'),
      occurrence: 1,
      copies: 2,
    );

    expect(server.songs['p0'], ['1', '2']);
  });

  test('a reorder of the listed songs is written', () async {
    server
      ..names['p0'] = 'M'
      ..songs['p0'] = ['1', '2'];

    await actions().reorder(mine('p0'), [_full('1'), _full('2')], 0, 1);

    expect(server.songs['p0'], ['2', '1']);
  });

  test('a device playlist is uploaded and stored under full ids', () async {
    final localId = await devicePlaylist([_full('1'), _full('2')]);

    final result = await actions().uploadToServer(localId);

    expect(result.serverId, _full('p0'));
    expect(result.deviceCopyKept, isFalse);
    expect(server.songs['p0'], ['1', '2']);
    expect(
      (await db.playlistDao.watchPlaylistSongs(_full('p0')).first).map(
        (song) => song.id,
      ),
      [_full('1'), _full('2')],
    );
  });

  test('uploading again after a partial upload completes it', () async {
    final localId = await devicePlaylist(_long.map(_full).toList());
    server.refused = _long[25];
    await expectLater(
      actions().uploadToServer(localId),
      throwsA(isA<PlaylistPartlySavedException>()),
    );
    server.refused = null;

    final result = await actions().uploadToServer(localId);

    expect(result.serverId, _full('p0'));
    expect((result.kept, result.total, result.deviceCopyKept), (30, 30, false));
    expect(server.songs.keys, ['p0']);
    expect(server.songs['p0'], _long);
  });

  test('a mix does not hold its own seed', () async {
    final batch = await container
        .read(recommendationServiceProvider)
        .serverMix(_full('ext-12'));

    expect(batch.songs.map((song) => song.id), [_full('13')]);
  });
}
