import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/album_query.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/music_source.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';

import '../../support/subsonic_answers.dart';

const _key = 'abcd2345';

// Recorded answers: each holds only what its endpoint sends back.
const _ref = {'id': 'ar1', 'name': 'A'};
const _song = {
  'id': 's1',
  'parent': 'd1',
  'albumId': 'al1',
  'artistId': 'ar1',
  'coverArt': 'c1',
  'title': 'T',
  'artists': [_ref],
  'albumArtists': [_ref],
  'contributors': [
    {'role': 'composer', 'artist': _ref},
  ],
};
const _album = {
  'id': 'al1',
  'artistId': 'ar1',
  'coverArt': 'c1',
  'name': 'N',
  'songCount': 1,
  'artists': [_ref],
};
const _artist = {'id': 'ar1', 'coverArt': 'c1', 'name': 'A'};
const _playlist = {'id': 'p1', 'coverArt': 'c1', 'name': 'P', 'songCount': 1};

List<String> _songPaths(String at) => [
  for (final field in ['id', 'parent', 'albumId', 'artistId', 'coverArt'])
    '$at.$field',
  '$at.artists.0.id',
  '$at.albumArtists.0.id',
  '$at.contributors.0.artist.id',
];
List<String> _albumPaths(String at) => [
  '$at.id',
  '$at.artistId',
  '$at.coverArt',
  '$at.artists.0.id',
];
List<String> _artistPaths(String at) => ['$at.id', '$at.coverArt'];

typedef _Case = ({
  Future<Object?> Function(SubsonicApiClient c) call,
  String endpoint,
  Map<String, Object?> sent,
  Map<String, Object?> answer,
  List<String> changed,
});

_Case _case(
  Future<Object?> Function(SubsonicApiClient c) call,
  String endpoint,
  Map<String, Object?> sent, [
  Map<String, Object?> answer = const {},
  List<String> changed = const [],
]) => (
  call: call,
  endpoint: endpoint,
  sent: sent,
  answer: answer,
  changed: changed,
);

_Case _similar(
  Future<Object?> Function(SubsonicApiClient c) call,
  String endpoint,
  String node,
) => _case(
  call,
  endpoint,
  {'id': 's9', 'count': 50},
  {
    node: {
      'song': [_song],
    },
  },
  _songPaths('$node.song.0'),
);

_Case _songCase(Future<Object?> Function(SubsonicApiClient c) call) =>
    _case(call, 'getSong', {'id': 's1'}, {'song': _song}, _songPaths('song'));

_Case _artistCase(Future<Object?> Function(SubsonicApiClient c) call) => _case(
  call,
  'getArtist',
  {'id': 'ar1'},
  {
    'artist': {
      ..._artist,
      'album': [_album],
    },
  },
  [..._artistPaths('artist'), ..._albumPaths('artist.album.0')],
);

_Case _artistInfo(Future<Object?> Function(SubsonicApiClient c) call) => _case(
  call,
  'getArtistInfo2',
  {'id': 'ar1'},
  {
    'artistInfo2': {
      'musicBrainzId': 'mb',
      'similarArtist': [_artist],
    },
  },
  _artistPaths('artistInfo2.similarArtist.0'),
);

_Case _albumInfo(Future<Object?> Function(SubsonicApiClient c) call) => _case(
  call,
  'getAlbumInfo2',
  {'id': 'al1'},
  {
    'albumInfo2': {'musicBrainzId': 'mb'},
  },
);

_Case _albums(
  Future<Object?> Function(SubsonicApiClient c) call,
  Map<String, Object?> sent,
) => _case(call, 'getAlbumList2', sent, {
  'albumList2': {
    'album': [_album],
  },
}, _albumPaths('albumList2.album.0'));

_Case _starred(Future<Object?> Function(SubsonicApiClient c) call) => _case(
  call,
  'getStarred2',
  {},
  {
    'starred2': {
      'song': [_song],
      'album': [_album],
      'artist': [_artist],
    },
  },
  [
    ..._songPaths('starred2.song.0'),
    ..._albumPaths('starred2.album.0'),
    ..._artistPaths('starred2.artist.0'),
  ],
);

_Case _search(
  Future<Object?> Function(SubsonicApiClient c) call,
  Map<String, Object?> sent,
) => _case(
  call,
  'search3',
  sent,
  {
    'searchResult3': {
      'song': [_song],
      'album': [_album],
      'artist': [_artist],
    },
  },
  [
    ..._songPaths('searchResult3.song.0'),
    ..._albumPaths('searchResult3.album.0'),
    ..._artistPaths('searchResult3.artist.0'),
  ],
);

Map<String, Object?> _page(
  String query, {
  int artists = 20,
  int albums = 20,
  int songs = 20,
}) => {
  'query': query,
  'artistCount': artists,
  'albumCount': albums,
  'songCount': songs,
  'artistOffset': 0,
  'albumOffset': 0,
  'songOffset': 0,
};

_Case _getPlaylist(Future<Object?> Function(SubsonicApiClient c) call) => _case(
  call,
  'getPlaylist',
  {'id': 'p1'},
  {
    'playlist': {
      ..._playlist,
      'entry': [_song],
    },
  },
  ['playlist.id', 'playlist.coverArt', ..._songPaths('playlist.entry.0')],
);

_Case _write(
  Future<Object?> Function(SubsonicApiClient c) call,
  String endpoint,
  Map<String, Object?> sent,
) => _case(
  call,
  endpoint,
  sent,
  {'playlist': _playlist},
  ['playlist.id', 'playlist.coverArt'],
);

/// Every public member of the client that sends or returns an id.
final Map<String, _Case> _requests = {
  'getArtists': _case((c) => c.getArtists(), 'getArtists', {}, {
    'artists': {
      'index': [
        {
          'name': 'A',
          'artist': [_artist],
        },
      ],
    },
  }, _artistPaths('artists.index.0.artist.0')),
  'getArtist': _artistCase((c) => c.getArtist(c.fullId('ar1'))),
  'getAlbum': _case(
    (c) => c.getAlbum(c.fullId('al1')),
    'getAlbum',
    {'id': 'al1'},
    {
      'album': {
        ..._album,
        'song': [_song],
      },
    },
    [..._albumPaths('album'), ..._songPaths('album.song.0')],
  ),
  'getSong': _songCase((c) => c.getSong(c.fullId('s1'))),
  'getSongPayload': _songCase((c) => c.getSongPayload(c.fullId('s1'))),
  'getMusicDirectoryPayload': _case(
    (c) => c.getMusicDirectoryPayload(c.fullId('d1')),
    'getMusicDirectory',
    {'id': 'd1'},
    {
      'directory': {
        'id': 'd1',
        'parent': 'd0',
        'child': [_song],
      },
    },
    ['directory.id', 'directory.parent', ..._songPaths('directory.child.0')],
  ),
  'getArtistInfo2': _artistInfo((c) => c.getArtistInfo2(c.fullId('ar1'))),
  'getArtistInfo': _artistInfo((c) => c.getArtistInfo(c.fullId('ar1'))),
  'getAlbumInfo2': _albumInfo((c) => c.getAlbumInfo2(c.fullId('al1'))),
  'getAlbumInfo': _albumInfo((c) => c.getAlbumInfo(c.fullId('al1'))),
  'getAlbumList2': _albums((c) => c.getAlbumList2(type: 'newest'), {
    'type': 'newest',
    'size': 20,
    'offset': 0,
  }),
  'getAlbums': _albums((c) => c.getAlbums(const NewestAlbums()), {
    'type': 'newest',
    'size': 20,
    'offset': 0,
  }),
  'getSongsByGenre': _case(
    (c) => c.getSongsByGenre('g'),
    'getSongsByGenre',
    {'genre': 'g', 'count': 20, 'offset': 0},
    {
      'songsByGenre': {
        'song': [_song],
      },
    },
    _songPaths('songsByGenre.song.0'),
  ),
  'getIndexes': _case(
    (c) => c.getIndexes(),
    'getIndexes',
    {},
    {
      'indexes': {
        'index': [
          {
            'name': 'A',
            'artist': [_artist],
          },
        ],
        'shortcut': [_artist],
        'child': [_artist],
      },
    },
    [
      ..._artistPaths('indexes.index.0.artist.0'),
      ..._artistPaths('indexes.shortcut.0'),
      ..._artistPaths('indexes.child.0'),
    ],
  ),
  'getRandomSongs': _case(
    (c) => c.getRandomSongs(),
    'getRandomSongs',
    {'size': 20},
    {
      'randomSongs': {
        'song': [_song],
      },
    },
    _songPaths('randomSongs.song.0'),
  ),
  'getStarred2': _starred((c) => c.getStarred2()),
  'getFavourites': _starred((c) => c.getFavourites()),
  'getInstantMix': _similar(
    (c) => c.getInstantMix(c.fullId('s9')),
    'getInstantMix',
    'instantMix',
  ),
  'getSimilarSongs2': _similar(
    (c) => c.getSimilarSongs2(c.fullId('s9')),
    'getSimilarSongs2',
    'similarSongs2',
  ),
  'getSimilarSongs': _similar(
    (c) => c.getSimilarSongs(c.fullId('s9')),
    'getSimilarSongs2',
    'similarSongs2',
  ),
  'getSimilar': _similar(
    (c) => c.getSimilar(c.fullId('s9')),
    'getSimilarSongs2',
    'similarSongs2',
  ),
  'getLegacySimilarSongs': _similar(
    (c) => c.getLegacySimilarSongs(c.fullId('s9')),
    'getSimilarSongs',
    'similarSongs',
  ),
  'getSonicSimilarTracks': _case(
    (c) => c.getSonicSimilarTracks(c.fullId('s9')),
    'getSonicSimilarTracks',
    {'id': 's9', 'count': 50},
    {
      'sonicMatch': [
        {'entry': _song},
      ],
    },
    _songPaths('sonicMatch.0.entry'),
  ),
  'search3': _search((c) => c.search3(query: 'q'), _page('q')),
  'search': _search((c) => c.search('q'), _page('q')),
  'getAllSongsPage': _search(
    (c) => c.getAllSongsPage(size: 5),
    _page('', artists: 0, albums: 0, songs: 5),
  ),
  'getPlaylists': _case(
    (c) => c.getPlaylists(),
    'getPlaylists',
    {},
    {
      'playlists': {
        'playlist': [_playlist],
      },
    },
    ['playlists.playlist.0.id', 'playlists.playlist.0.coverArt'],
  ),
  'getPlaylist': _getPlaylist((c) => c.getPlaylist(c.fullId('p1'))),
  'createPlaylist': _write(
    (c) => c.createPlaylist('n', songIds: [c.fullId('s1'), c.fullId('s2')]),
    'createPlaylist',
    {
      'name': 'n',
      'songId': ['s1', 's2'],
    },
  ),
  'updatePlaylist': _write(
    (c) => c.updatePlaylist(id: c.fullId('p1'), songIdsToAdd: [c.fullId('s1')]),
    'updatePlaylist',
    {
      'playlistId': 'p1',
      'songIdToAdd': ['s1'],
    },
  ),
  'addToPlaylist': _write(
    (c) => c.addToPlaylist(c.fullId('p1'), [c.fullId('s1'), c.fullId('s2')]),
    'updatePlaylist',
    {
      'playlistId': 'p1',
      'songIdToAdd': ['s1', 's2'],
    },
  ),
  'renamePlaylist': _write(
    (c) => c.renamePlaylist(c.fullId('p1'), 'n'),
    'updatePlaylist',
    {'playlistId': 'p1', 'name': 'n'},
  ),
  'removeFromPlaylist': _write(
    (c) => c.removeFromPlaylist(c.fullId('p1'), [0]),
    'updatePlaylist',
    {
      'playlistId': 'p1',
      'songIndexToRemove': [0],
    },
  ),
  'replacePlaylistSongs': _write(
    (c) => c.replacePlaylistSongs(
      playlistId: c.fullId('p1'),
      songIds: [c.fullId('s1')],
    ),
    'createPlaylist',
    {
      'playlistId': 'p1',
      'songId': ['s1'],
    },
  ),
  'deletePlaylist': _case(
    (c) => c.deletePlaylist(c.fullId('p1')),
    'deletePlaylist',
    {'id': 'p1'},
  ),
  'getLyricsBySongId': _case(
    (c) => c.getLyricsBySongId(c.fullId('s1')),
    'getLyricsBySongId',
    {'id': 's1'},
  ),
  'star': _case((c) => c.star(c.fullId('al1'), itemType: 'album'), 'star', {
    'albumId': 'al1',
  }),
  'unstar': _case(
    (c) => c.unstar(c.fullId('ar1'), itemType: 'artist'),
    'unstar',
    {'artistId': 'ar1'},
  ),
  'setFavourite': _case(
    (c) => c.setFavourite(c.fullId('s1'), ItemKind.song, true),
    'star',
    {'id': 's1'},
  ),
  'setRating': _case((c) => c.setRating(c.fullId('s1'), 3), 'setRating', {
    'id': 's1',
    'rating': 3,
  }),
  'rate': _case((c) => c.rate(c.fullId('s1'), ItemKind.song, 3), 'setRating', {
    'id': 's1',
    'rating': 3,
  }),
  'scrobble': _case((c) => c.scrobble(c.fullId('s1')), 'scrobble', {
    'id': 's1',
    'submission': false,
  }),
  'reportPlayback': _case(
    (c) => c.reportPlayback(c.fullId('s1'), PlaybackEvent.played),
    'scrobble',
    {'id': 's1', 'submission': true},
  ),
  'updateInternetRadioStation': _case(
    (c) => c.updateInternetRadioStation(
      id: c.fullId('r1'),
      name: 'n',
      streamUrl: 'u',
    ),
    'updateInternetRadioStation',
    {'id': 'r1', 'name': 'n', 'streamUrl': 'u', 'homepageUrl': ''},
  ),
  'deleteInternetRadioStation': _case(
    (c) => c.deleteInternetRadioStation(c.fullId('r1')),
    'deleteInternetRadioStation',
    {'id': 'r1'},
  ),
  'getInternetRadioStations': _case(
    (c) => c.getInternetRadioStations(),
    'getInternetRadioStations',
    {},
    {
      'internetRadioStations': {
        'internetRadioStation': [
          {'id': 'r1', 'name': 'n', 'streamUrl': 'u'},
        ],
      },
    },
    ['internetRadioStations.internetRadioStation.0.id'],
  ),
};

/// The members that only build an address.
final Map<String, Future<Uri> Function(SubsonicApiClient c)> _addresses = {
  'streamUrl': (c) async => c.streamUrl(id: c.fullId('s1')),
  'streamUri': (c) => c.streamUri(c.fullId('s1')),
  'downloadUrl': (c) async => c.downloadUrl(id: c.fullId('s1')),
  'originalUri': (c) => c.originalUri(c.fullId('s1')),
  'getCoverArtUrl': (c) async => c.getCoverArtUrl(id: c.fullId('s1')),
  'artworkUri': (c) async => c.artworkUri(c.fullId('s1')),
  'authenticateCoverArtUri': (c) async =>
      c.authenticateCoverArtUri(c.getCoverArtUrl(id: c.fullId('s1'))),
};

const _noIds = {
  'features',
  'mediaHeaders',
  'knownIdKeys',
  'fullId',
  'rawId',
  'close',
  'ping',
  'serverFingerprint',
  'getOpenSubsonicExtensions',
  'getMusicFolders',
  'getLibraries',
  'getGenres',
  'getScanStatus',
  'getLyrics',
  'getUserIsAdmin',
  'createInternetRadioStation',
};

const _auth = {'u', 't', 's', 'v', 'c', 'f'};

const _idNames = {
  'id',
  'albumId',
  'artistId',
  'playlistId',
  'songId',
  'songIdToAdd',
};

/// Makes the tables above pass ids that are not this client's own: each ends
/// in [tail] instead. Every request it starts is kept in [started].
class _Foreign extends SubsonicApiClient {
  new(
    this.tail, {
    required super.idKey,
    required super.dio,
    required this.started,
  }) : super(
         baseUrl: 'https://example.com',
         authConfig: const SubsonicAuthConfig(
           username: 'alice',
           password: 'secret',
           apiVersion: '1.16.1',
         ),
         readKnownIdKeys: () => {_key, 'other234'},
         enableLogging: false,
       );

  final String tail;
  final List<RequestOptions> started;

  @override
  String fullId(String raw) => '$raw$tail';
}

Map<String, Object?> _own(Map<String, dynamic> query) =>
    {...query}..removeWhere((name, _) => _auth.contains(name));

/// The paths at which the two trees differ.
List<String> _changed(Object? before, Object? after, [String at = '']) {
  String into(Object? name) => at.isEmpty ? '$name' : '$at.$name';
  if (before is Map && after is Map) {
    return [
      for (final name in before.keys)
        ..._changed(before[name], after[name], into(name)),
    ];
  }
  if (before is List && after is List) {
    return [
      for (var i = 0; i < before.length; i++)
        ..._changed(before[i], after[i], into(i)),
    ];
  }
  return before == after ? const [] : [at];
}

/// Every entity id a result holds.
Iterable<String?> _ids(Object? result) sync* {
  switch (result) {
    case final List<Object?> list:
      for (final entry in list) {
        yield* _ids(entry);
      }
    case final Map<Object?, Object?> map:
      for (final MapEntry(:key, :value) in map.entries) {
        if (const {
          'id',
          'parent',
          'albumId',
          'artistId',
          'coverArt',
        }.contains(key)) {
          yield value as String?;
        } else {
          yield* _ids(value);
        }
      }
    case final Song song:
      yield* [song.id, song.albumId, song.artistId, song.coverArt];
    case final Album album:
      yield* [album.id, album.artistId, album.coverArt];
      yield* album.artists.map((artist) => artist.id);
      yield* _ids(album.songs);
    case final Artist artist:
      yield* [artist.id, artist.coverArt];
      yield* _ids(artist.albums);
    case final Playlist playlist:
      yield* [playlist.id, playlist.coverArt];
      yield* _ids(playlist.entries);
    case final InternetRadioStation station:
      yield station.id;
    case final ArtistInfo info:
      yield* _ids(info.similarArtists);
    case final Indexes indexes:
      for (final index in indexes.indexes) {
        yield* _ids(index.artists);
      }
      yield* _ids(indexes.shortcut);
      yield* _ids(indexes.child);
    case final SearchResult3 found:
      yield* _ids([...found.songs, ...found.albums, ...found.artists]);
    case final StarredContent starred:
      yield* _ids([...starred.songs, ...starred.albums, ...starred.artists]);
  }
}

(SubsonicApiClient, List<RequestOptions>) _client(
  Map<String, Object?> answer, {
  String key = _key,
  bool formPost = false,
  Interceptor? interceptor,
}) => clientFor(
  [(200, ok(answer.isEmpty ? '' : ',${_inner(answer)}'))],
  idKey: key,
  knownIdKeys: {if (key.isNotEmpty) key, 'other234'},
  formPost: formPost,
  interceptor: interceptor,
);

String _inner(Map<String, Object?> answer) {
  final json = jsonEncode(answer);
  return json.substring(1, json.length - 1);
}

void main() {
  test('every public member is in a table or has no id', () {
    final source = File('lib/src/api/subsonic_api_client.dart')
        .readAsStringSync();
    final body = source.substring(source.indexOf('class SubsonicApiClient'));
    final declared = RegExp(
      r'^  (?:static )?(?:[A-Z]\w*|void|bool|int)(?:<[^\n=(]*>)?\??\s+'
      r'(?:get )?([a-z]\w*)',
      multiLine: true,
    ).allMatches(body).map((match) => match[1]!).toSet();
    expect(declared, {..._requests.keys, ..._addresses.keys, ..._noIds});
  });

  test('one way in and one way out', () {
    final source = File('lib/src/api/subsonic_api_client.dart')
        .readAsStringSync();
    expect('_dio.request'.allMatches(source), hasLength(1));
    expect('_addIdKey(root)'.allMatches(source), hasLength(1));
  });

  for (final key in [_key, '']) {
    group(key.isEmpty ? 'unkeyed client' : 'keyed client', () {
      for (final MapEntry(key: name, value: entry) in _requests.entries) {
        test(name, () async {
          Object? decoded;
          final (client, requests) = _client(
            entry.answer,
            key: key,
            interceptor: InterceptorsWrapper(
              onResponse: (response, handler) {
                decoded = (response.data as Map)['subsonic-response'];
                handler.next(response);
              },
            ),
          );

          final result = await entry.call(client);

          expect(requests.single.path, '/rest/${entry.endpoint}.view');
          expect(_own(requests.single.queryParameters), entry.sent);
          final before = (jsonDecode(ok('')) as Map)['subsonic-response'];
          expect(
            _changed({...before as Map, ...entry.answer}, decoded),
            unorderedEquals(key.isEmpty ? const <String>[] : entry.changed),
          );
          final ids = _ids(result).nonNulls;
          expect(
            ids,
            everyElement(
              key.isEmpty ? isNot(contains('~')) : endsWith('~$key'),
            ),
          );
          if (result != null && entry.changed.isNotEmpty) {
            expect(ids, isNotEmpty);
          }
        });
      }

      for (final MapEntry(key: name, value: call) in _addresses.entries) {
        test(name, () async {
          final (client, _) = _client(const {}, key: key);
          final uri = await call(client);
          expect(uri.queryParameters['id'], 's1');
          final cover = uri.path.endsWith('/getCoverArt.view');
          expect(uri.hasFragment, cover && key.isNotEmpty);
          if (cover) expect(coverArtIdOf(uri), client.fullId('s1'));
        });
      }
    });
  }

  group('an id of another profile is not sent:', () {
    // A keyed client refuses a bare id too: it is the unkeyed profile's.
    for (final (key, tail) in [
      (_key, '~other234'),
      (_key, ''),
      ('', '~other234'),
    ]) {
      _Foreign client() {
        final started = <RequestOptions>[];
        final dio = Dio(BaseOptions(baseUrl: 'https://example.com'))
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                started.add(options);
                handler.reject(DioException(requestOptions: options));
              },
            ),
          );
        return _Foreign(tail, idKey: key, dio: dio, started: started);
      }

      final calls = <String, Future<Object?> Function(SubsonicApiClient c)>{
        for (final MapEntry(key: name, :value) in _requests.entries)
          if (value.sent.keys.any(_idNames.contains)) name: value.call,
        // Signing an address never throws: it has its own test.
        for (final MapEntry(key: name, :value) in _addresses.entries)
          if (name != 'authenticateCoverArtUri') name: value,
      };
      for (final MapEntry(key: name, value: call) in calls.entries) {
        test('$name, key "$key", tail "$tail"', () async {
          final foreign = client();
          await expectLater(
            () async => await call(foreign),
            throwsA(isA<ForeignIdError>()),
          );
          expect(foreign.started, isEmpty);
        });
      }
    }

    test('one foreign song in a list of own ones', () async {
      final (client, requests) = _client(const {});
      final mixed = [client.fullId('s1'), 's2~other234'];
      for (final call in <Future<Object?> Function()>[
        () => client.createPlaylist('n', songIds: mixed),
        () => client.addToPlaylist(client.fullId('p1'), mixed),
        () => client.replacePlaylistSongs(
          playlistId: client.fullId('p1'),
          songIds: mixed,
        ),
      ]) {
        await expectLater(call, throwsA(isA<ForeignIdError>()));
      }
      expect(requests, isEmpty);
    });
  });

  test('with one server every id goes out as it is', () async {
    for (final known in [
      <String>{},
      {'removedk'},
    ]) {
      final (client, requests) = clientFor([(200, ok(''))], knownIdKeys: known);
      for (final id in ['a~b', '~', 'x~', '~x', 'a~bbbbbbbb']) {
        await client.star(id);
        expect(requests.last.queryParameters['id'], id);
      }
    }
  });

  test('only the key and the rating check ask for a raw id', () {
    final users = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if ('.rawId('.allMatches(file.readAsStringSync()).length case final n
              when n > 0)
            file.uri.pathSegments.last: n,
    };
    expect(users.keys, {'annotation_sync_dispatcher.dart'});
    expect(users['annotation_sync_dispatcher.dart'], 1);
    expect(
      File('lib/src/api/source_for.dart').readAsStringSync(),
      isNot(contains('rawId:')),
    );
  });

  test('a raw id ending in the key goes back as the server sent it', () async {
    final (client, requests) = _client({
      'song': {'id': 'x~$_key', 'title': 'T'},
    });
    final song = await client.getSong(client.fullId('first'));
    expect(song.id, 'x~$_key~$_key');
    await client.getSong(song.id);
    expect(requests.last.queryParameters['id'], 'x~$_key');
  });

  test('int ids become text for a keyed client only', () async {
    const answer = {
      'song': {'id': 7, 'albumId': 8, 'coverArt': '', 'title': 'T'},
    };
    final (keyed, _) = _client(answer);
    final song = await keyed.getSong(keyed.fullId('7'));
    expect((song.id, song.albumId, song.coverArt), ('7~$_key', '8~$_key', ''));
    final (unkeyed, _) = _client(answer, key: '');
    expect(await unkeyed.getSongPayload('7'), answer['song']);
  });

  test('library ids stay as they are', () async {
    final (client, _) = _client({
      'musicFolders': {
        'musicFolder': [
          {'id': 0, 'name': 'A'},
          {'id': 'two', 'name': 'B'},
        ],
      },
    });
    expect((await client.getMusicFolders()).map((l) => l.id), ['0', 'two']);
  });

  test('a form body holds raw ids and the list given stays', () async {
    for (final key in [_key, '']) {
      final (client, requests) = _client(const {}, key: key, formPost: true);
      final ids = [for (var i = 0; i < 400; i++) client.fullId('song$i')];
      final given = [...ids];
      await client.replacePlaylistSongs(
        playlistId: client.fullId('p1'),
        songIds: ids,
      );
      final body = requests.single.data as Map<String, dynamic>;
      expect(requests.single.method, 'POST');
      expect(body['playlistId'], 'p1');
      expect(body['songId'], [for (var i = 0; i < 400; i++) 'song$i']);
      expect(ids, given);
      if (key.isEmpty) expect(identical(body['songId'], ids), isTrue);
    }
  });

  test('a made-up playlist keeps the id passed', () async {
    final (client, _) = _client(const {});
    final renamed = await client.updatePlaylist(id: client.fullId('p1'));
    expect(renamed.id, client.fullId('p1'));
    expect((await client.createPlaylist('n')).id, 'created');
  });

  test('the seed is not its own sonic neighbour', () async {
    final (client, _) = _client({
      'sonicMatch': [
        {'entry': _song},
      ],
    });
    expect(await client.getSonicSimilarTracks(client.fullId('s1')), isEmpty);
  });

  const odd = [
    'a b',
    '100%',
    'a%20b',
    'x#y',
    'é',
    'https://host/a.jpg?x=1&y=2#z',
  ];

  test('odd cover ids reach the server and the address unchanged', () async {
    for (final raw in odd) {
      final (client, requests) = _client({
        'song': {'id': 's1', 'title': 'T', 'coverArt': raw},
      });
      final song = await client.getSong(client.fullId('s1'));
      expect(song.coverArt, '$raw~$_key');
      final uri = Uri.parse(
        client.getCoverArtUrl(id: song.coverArt!).toString(),
      );
      expect(uri.queryParameters['id'], raw);
      expect(coverArtIdOf(uri), '$raw~$_key');
      await client.star(song.coverArt!);
      expect(requests.last.queryParameters['id'], raw);

      final (unkeyed, _) = _client(const {}, key: '');
      final plain = unkeyed.getCoverArtUrl(id: raw, size: 9);
      expect(plain.toString(), isNot(contains('#')));
      expect(coverArtIdOf(plain), raw);
    }
  });

  test('only a cover address of this key is signed', () {
    final (client, _) = _client(const {});
    final (unkeyed, _) = _client(const {}, key: '');
    final own = client.getCoverArtUrl(id: client.fullId('c1'), size: 64);
    final theirs = unkeyed.getCoverArtUrl(id: 'c1', size: 64);

    final signed = client.authenticateCoverArtUri(own);
    expect(signed.fragment, own.fragment);
    expect(signed.queryParameters['id'], 'c1');
    expect(signed.queryParameters['size'], '64');
    expect(signed.queryParameters['t'], isNot(own.queryParameters['t']));

    final other = own.replace(fragment: 'c1~other234');
    expect(identical(client.authenticateCoverArtUri(other), other), isTrue);
    expect(identical(client.authenticateCoverArtUri(theirs), theirs), isTrue);
    expect(identical(unkeyed.authenticateCoverArtUri(other), other), isTrue);
    expect(
      unkeyed.authenticateCoverArtUri(theirs).queryParameters['t'],
      isNot(theirs.queryParameters['t']),
    );
    for (final address in ['file:///tmp/a.jpg', 'a.jpg', 'data:,x']) {
      final uri = Uri.parse(address);
      expect(client.authenticateCoverArtUri(uri), uri);
      expect(unkeyed.authenticateCoverArtUri(uri), uri);
    }
    final external = Uri.parse('https://elsewhere.test/a.jpg?id=c1#%FF');
    expect(client.authenticateCoverArtUri(external), external);
  });
}
