import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/album_query.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/utils/network_usage_meter.dart';

import '../../support/subsonic_answers.dart';

typedef _Call = Future<Object?> Function(SubsonicApiClient client);

// Every list call that reads code 70 as a failure.
final _strictLists = <String, _Call>{
  'getGenres': (c) => c.getGenres(),
  'getSongsByGenre': (c) => c.getSongsByGenre('Rock'),
  'getAlbums': (c) => c.getAlbums(const AlbumsByName()),
  'getRandomSongs genre': (c) => c.getRandomSongs(genre: 'Rock'),
  'getRandomSongs fromYear': (c) => c.getRandomSongs(fromYear: 1999),
  'getRandomSongs toYear': (c) => c.getRandomSongs(toYear: 1999),
  'getRandomSongs library': (c) => c.getRandomSongs(libraryId: '1'),
  'getArtists library': (c) => c.getArtists(libraryId: '1'),
  'getStarred2': (c) => c.getStarred2(),
  'getStarred2 library': (c) => c.getStarred2(libraryId: '1'),
  'getPlaylists': (c) => c.getPlaylists(),
  'search3': (c) => c.search3(query: 'a'),
  'search': (c) => c.search('a'),
  'getAllSongsPage': (c) => c.getAllSongsPage(size: 10),
};

// The sync engine reads a "not found" from these two as "no such method" and
// takes another way to the catalog (library_sync_engine.dart,
// _isIndexesUnsupported), so they keep it.
final _fallbackLists = <String, _Call>{
  'getArtists': (c) => c.getArtists(),
  'getAlbumList2': (c) => c.getAlbumList2(type: 'newest'),
};

final _itemCalls = <String, _Call>{
  'getArtist': (c) => c.getArtist('a'),
  'getAlbum': (c) => c.getAlbum('a'),
  'getSong': (c) => c.getSong('a'),
  'getPlaylist': (c) => c.getPlaylist('a'),
};

final _bareNotFound = isA<SubsonicEndpointNotFoundException>();
final _itemNotFound = allOf(
  isA<SubsonicNotFoundException>(),
  isNot(isA<SubsonicEndpointNotFoundException>()),
);
final _listCode70 = allOf(
  isA<SubsonicGenericException>().having((e) => e.code, 'code', 70),
  isNot(isA<SubsonicNotFoundException>()),
);

void main() {
  Future<void> expectError(
    _Call call,
    (int, String) answer,
    Matcher matcher, {
    String contentType = Headers.jsonContentType,
    String? reason,
  }) => expectLater(
    call(clientFor([answer], contentType: contentType).$1),
    throwsA(matcher),
    reason: reason,
  );

  /// Nothing else that goes wrong reads as an empty list or as "not found".
  Future<void> expectOtherFailures(_Call call) async {
    final failure = allOf(
      isA<SubsonicException>(),
      isNot(isA<SubsonicNotFoundException>()),
    );
    for (final answer in [
      (401, '{}'),
      (403, '{}'),
      (500, '{}'),
      (200, failed(40)),
      (200, failed(50)),
      (0, ''),
    ]) {
      await expectError(call, answer, failure, reason: '$answer');
    }
    await expectError(
      call,
      (200, '<html>Sign in</html>'),
      failure,
      contentType: 'text/html',
    );
  }

  group('errors', () {
    for (final MapEntry(key: name, value: call) in _strictLists.entries) {
      test('$name never reads a failure as empty or missing', () async {
        await expectError(call, (200, failed(70)), _listCode70);
        await expectError(call, (404, failed(70)), _listCode70);
        await expectError(call, (404, '{"status":404}'), _bareNotFound);
        await expectOtherFailures(call);
      });
    }

    test('the two calls the sync engine falls back from keep theirs', () async {
      for (final call in _fallbackLists.values) {
        await expectError(call, (200, failed(70)), _itemNotFound);
        await expectError(call, (404, failed(70)), _itemNotFound);
        await expectError(call, (404, '{}'), _bareNotFound);
        await expectOtherFailures(call);
      }
    });

    test('unfiltered random is not one of the strict lists', () async {
      await expectError((c) => c.getRandomSongs(), (
        200,
        failed(70),
      ), _itemNotFound);
    });

    test('item calls keep a strict not-found apart from a bare 404', () async {
      for (final call in _itemCalls.values) {
        await expectError(call, (200, failed(70)), _itemNotFound);
        await expectError(call, (404, failed(70)), _itemNotFound);
        await expectError(call, (404, '{}'), _bareNotFound);
      }
    });

    test('a missing or broken list fails in the new calls', () async {
      final broken = <_Call, List<String>>{
        (c) => c.getGenres(): ['', ',"genres":{"genre":["Rock"]}'],
        (c) => c.getSongsByGenre('Rock'): ['', ',"songsByGenre":[]'],
        (c) => c.getAlbums(const AlbumsByName()): [
          '',
          ',"albumList2":{"album":[{}]}',
        ],
        (c) => c.getRandomSongs(genre: 'Rock'): [
          '',
          ',"randomSongs":{"song":[1]}',
        ],
        (c) => c.search('a'): ['', ',"searchResult3":{"song":[1]}'],
        (c) => c.getAllSongsPage(size: 5): ['', ',"searchResult3":[]'],
      };
      for (final MapEntry(key: call, value: payloads) in broken.entries) {
        for (final payload in payloads) {
          await expectError(
            call,
            (200, ok(payload)),
            isA<SubsonicIncompleteResponseException>(),
            reason: payload,
          );
        }
      }
    });

    test('search3 and unfiltered random stay lenient', () async {
      final (client, _) = clientFor([(200, ok(''))]);
      expect(await client.getRandomSongs(), isEmpty);
      expect((await client.search3(query: 'a')).songs, isEmpty);
    });
  });

  group('genres', () {
    test('reads what Navidrome, gonic and Airsonic-Advanced answer', () async {
      // Measured on Navidrome 0.65.0, gonic 0.23.0, Airsonic-Advanced 11.0.0.
      final answers = <String, List<Genre>>{
        '[{"value":"Drum \u0026 Bass","songCount":3,"albumCount":2},'
            '{"value":"Rock","songCount":3,"albumCount":2}]': const [
          Genre(name: 'Drum & Bass', songCount: 3, albumCount: 2),
          Genre(name: 'Rock', songCount: 3, albumCount: 2),
        ],
        '[{"value":"Drum \u0026 Bass","songCount":3,"albumCount":1},'
            '{"value":"Jazz","songCount":1,"albumCount":1},'
            '{"value":"Rock","songCount":3,"albumCount":2}]': const [
          Genre(name: 'Drum & Bass', songCount: 3, albumCount: 1),
          Genre(name: 'Jazz', songCount: 1, albumCount: 1),
          Genre(name: 'Rock', songCount: 3, albumCount: 2),
        ],
        '[{"songCount":3,"albumCount":2,"value":"Rock"},'
            '{"songCount":3,"albumCount":1,"value":"Drum & Bass"}]': const [
          Genre(name: 'Rock', songCount: 3, albumCount: 2),
          Genre(name: 'Drum & Bass', songCount: 3, albumCount: 1),
        ],
      };
      for (final MapEntry(key: list, value: genres) in answers.entries) {
        final (client, _) = clientFor([(200, ok(',"genres":{"genre":$list}'))]);
        expect(await client.getGenres(), genres);
      }
    });

    test('keeps spellings apart and skips a genre without a name', () async {
      final genres = await clientFor([
        (
          200,
          ok(
            ',"genres":{"genre":[{"value":"Rock "},{"value":"rock"},'
            '{"value":" "},{"songCount":2},{"value":1999,"songCount":"4"}]}',
          ),
        ),
      ]).$1.getGenres();
      expect(genres, const [
        Genre(name: 'Rock '),
        Genre(name: 'rock'),
        Genre(name: '1999', songCount: 4),
      ]);
      expect(
        await clientFor([(200, ok(',"genres":{}'))]).$1.getGenres(),
        isEmpty,
      );
    });
  });

  group('queries', () {
    Future<RequestOptions> sent(String payload, _Call call) async {
      final (client, requests) = clientFor([(200, ok(payload))]);
      await call(client);
      return requests.single;
    }

    // Without the sign-in parameters the interceptor adds.
    Map<String, dynamic> own(RequestOptions request) => {
      for (final MapEntry(:key, :value) in request.queryParameters.entries)
        if (!const {'u', 't', 's', 'p', 'v', 'c', 'f'}.contains(key))
          key: value,
    };

    test('every album query', () async {
      final queries = <AlbumQuery, Map<String, dynamic>>{
        const AlbumsByName(): {'type': 'alphabeticalByName'},
        const AlbumsByArtist(): {'type': 'alphabeticalByArtist'},
        const NewestAlbums(): {'type': 'newest'},
        const AlbumsByYearDescending(): {
          'type': 'byYear',
          'fromYear': 9999,
          'toYear': 0,
        },
        const FrequentAlbums(): {'type': 'frequent'},
        const RandomAlbums(): {'type': 'random'},
        const AlbumsByGenre('Drum & Bass'): {
          'type': 'byGenre',
          'genre': 'Drum & Bass',
        },
        const AlbumsByYears(1990, 1999): {
          'type': 'byYear',
          'fromYear': 1990,
          'toYear': 1999,
        },
        const AlbumsByName(libraryId: '0'): {
          'type': 'alphabeticalByName',
          'musicFolderId': '0',
        },
        const AlbumsByArtist(libraryId: '1'): {
          'type': 'alphabeticalByArtist',
          'musicFolderId': '1',
        },
        const NewestAlbums(libraryId: '1'): {
          'type': 'newest',
          'musicFolderId': '1',
        },
        const AlbumsByYearDescending(libraryId: '1'): {
          'type': 'byYear',
          'fromYear': 9999,
          'toYear': 0,
          'musicFolderId': '1',
        },
        const FrequentAlbums(libraryId: '1'): {
          'type': 'frequent',
          'musicFolderId': '1',
        },
        const RandomAlbums(libraryId: '1'): {
          'type': 'random',
          'musicFolderId': '1',
        },
        const AlbumsByGenre('Rock', libraryId: '1'): {
          'type': 'byGenre',
          'genre': 'Rock',
          'musicFolderId': '1',
        },
        const AlbumsByYears(2000, 2000, libraryId: '1'): {
          'type': 'byYear',
          'fromYear': 2000,
          'toYear': 2000,
          'musicFolderId': '1',
        },
      };
      for (final MapEntry(key: query, value: parameters) in queries.entries) {
        final request = await sent(
          ',"albumList2":{}',
          (c) => c.getAlbums(query, size: 500, offset: 40),
        );
        expect(request.path, '/rest/getAlbumList2.view');
        expect(own(request), {...parameters, 'size': 500, 'offset': 40});
      }
      final genre = await sent(
        ',"albumList2":{}',
        (c) => c.getAlbums(const AlbumsByGenre('Drum & Bass')),
      );
      expect(genre.uri.query, contains('genre=Drum+%26+Bass'));
    });

    test('songs by genre, random, artists, starred, search', () async {
      var request = await sent(
        ',"songsByGenre":{}',
        (c) => c.getSongsByGenre('Drum & Bass'),
      );
      expect(request.path, '/rest/getSongsByGenre.view');
      expect(own(request), {'genre': 'Drum & Bass', 'count': 20, 'offset': 0});
      request = await sent(
        ',"songsByGenre":{}',
        (c) => c.getSongsByGenre('Rock', size: 500, offset: 9, libraryId: '0'),
      );
      expect(own(request), {
        'genre': 'Rock',
        'count': 500,
        'offset': 9,
        'musicFolderId': '0',
      });
      request = await sent(
        ',"randomSongs":{}',
        (c) => c.getRandomSongs(
          size: 500,
          genre: 'Rock',
          fromYear: 1990,
          toYear: 1999,
          libraryId: '1',
        ),
      );
      expect(own(request), {
        'size': 500,
        'genre': 'Rock',
        'fromYear': 1990,
        'toYear': 1999,
        'musicFolderId': '1',
      });
      request = await sent(
        ',"artists":{}',
        (c) => c.getArtists(libraryId: '1'),
      );
      expect(own(request), {'musicFolderId': '1'});
      request = await sent(
        ',"starred2":{}',
        (c) => c.getStarred2(libraryId: '1'),
      );
      expect(own(request), {'musicFolderId': '1'});
      request = await sent(
        ',"searchResult3":{}',
        (c) => c.search('a', songOffset: 3, libraryId: '1'),
      );
      expect(request.path, '/rest/search3.view');
      expect(own(request), {
        'query': 'a',
        'artistCount': 20,
        'albumCount': 20,
        'songCount': 20,
        'artistOffset': 0,
        'albumOffset': 0,
        'songOffset': 3,
        'musicFolderId': '1',
      });
      request = await sent(
        ',"searchResult3":{}',
        (c) => c.getAllSongsPage(size: 1000, offset: 2000),
      );
      expect(own(request), {
        'query': '',
        'artistCount': 0,
        'albumCount': 0,
        'songCount': 1000,
        'artistOffset': 0,
        'albumOffset': 0,
        'songOffset': 2000,
      });
    });

    test('without the new parameters nothing changes on the wire', () async {
      expect(own(await sent(',"randomSongs":{}', (c) => c.getRandomSongs())), {
        'size': 20,
      });
      expect(
        own(
          await sent(',"randomSongs":{}', (c) => c.getRandomSongs(size: 501)),
        ),
        {'size': 501},
      );
      expect(own(await sent(',"artists":{}', (c) => c.getArtists())), isEmpty);
      expect(
        own(await sent(',"starred2":{}', (c) => c.getStarred2())),
        isEmpty,
      );
      expect(
        own(
          await sent(
            ',"albumList2":{}',
            (c) => c.getAlbumList2(type: 'newest', size: 501),
          ),
        ),
        {'type': 'newest', 'size': 501, 'offset': 0},
      );
    });

    test('more than 500 is refused before a request is sent', () async {
      for (final call in <_Call>[
        (c) => c.getAlbums(const AlbumsByName(), size: 501),
        (c) => c.getSongsByGenre('Rock', size: 501),
        (c) => c.getRandomSongs(size: 501, genre: 'Rock'),
      ]) {
        final (client, requests) = clientFor([(200, ok(''))]);
        await expectLater(call(client), throwsArgumentError);
        expect(requests, isEmpty);
      }
    });
  });

  test('reads measured album answers', () async {
    // One entry each from Navidrome, gonic and Airsonic-Advanced, trimmed.
    for (final (entry, id, name, year) in [
      (
        '{"id":"6N9DGNuCgJnqOpQh3MLmur","name":"Album 1985",'
            '"artist":"Artist 1985","artistId":"6NKAonHfgoF7TCwgII1eS2",'
            '"songCount":2,"duration":6,'
            '"created":"2026-12-26T08:38:22.44061711Z","year":1985,'
            '"genre":"Rock","userRating":0,"genres":[{"name":"Rock"}],'
            '"originalReleaseDate":{},"releaseTypes":[],'
            '"artists":[{"id":"6NKAonHfgoF7TCwgII1eS2","name":"Artist 1985"}]}',
        '6N9DGNuCgJnqOpQh3MLmur',
        'Album 1985',
        1985,
      ),
      (
        '{"id":"al-4","created":"2026-12-26T08:38:18.827550137Z",'
            '"artistId":"ar-3","artist":"Artist 1999","title":"Album 1999",'
            '"album":"Album 1999","name":"Album 1999","songCount":2,'
            '"duration":6,"playCount":0,"played":"","genre":"Drum & Bass",'
            '"year":1999,"releaseTypes":[""]}',
        'al-4',
        'Album 1999',
        1999,
      ),
      (
        '{"id":"0","name":"Album 1994","artist":"Artist 1994","artistId":"1",'
            '"songCount":2,"duration":6,'
            '"created":"2026-12-26T08:38:18.621Z","year":1994,'
            '"genre":"Drum & Bass"}',
        '0',
        'Album 1994',
        1994,
      ),
    ]) {
      final (client, _) = clientFor([
        (200, ok(',"albumList2":{"album":[$entry]}')),
      ]);
      final album = (await client.getAlbums(const NewestAlbums())).single;
      expect((album.id, album.name, album.year), (id, name, year));
    }
  });

  test('reads measured song answers in every new song list', () async {
    // Songs by genre and random songs from the same three servers, trimmed.
    final entries = {
      '504UPVLUkl7Owbt2ImEWP6':
          '{"id":"504UPVLUkl7Owbt2ImEWP6","parent":"0PnsdTT6wb0Zd9DbPP7z89",'
          '"isDir":false,"title":"Song 6","album":"Album 1999",'
          '"artist":"Artist 1999","track":2,"year":1999,'
          '"genre":"Drum & Bass","size":24606,"suffix":"mp3","duration":3,'
          '"bitRate":64,"created":"2026-12-26T08:38:22.437958976Z",'
          '"albumId":"0PnsdTT6wb0Zd9DbPP7z89","bpm":0,"isrc":[],'
          '"genres":[{"name":"Drum & Bass"}],"replayGain":{}}',
      '0Tb6KaRSNOGzCPhlMLFBgo':
          '{"id":"0Tb6KaRSNOGzCPhlMLFBgo","parent":"6dKlRgRXiM7P67pqaOWKPk",'
          '"isDir":false,"title":"Song 3","album":"Album 1994",'
          '"artist":"Artist 1994","track":1,"year":1994,"genre":"Rock",'
          '"duration":3,"albumId":"6dKlRgRXiM7P67pqaOWKPk","replayGain":{}}',
      'tr-5':
          '{"id":"tr-5","album":"Album 1999","albumId":"al-4",'
          '"artist":"Artist 1999","artistId":"ar-3","bitRate":64,'
          '"contentType":"audio/mpeg","duration":3,"genre":"Drum & Bass",'
          '"isDir":false,"isVideo":false,"parent":"al-4","size":24606,'
          '"title":"Song 5","track":1,"year":1999,"replayGain":null,'
          '"played":""}',
      'tr-3':
          '{"id":"tr-3","album":"Album 1994","albumId":"al-3",'
          '"artist":"Artist 1994","duration":3,"title":"Song 3","track":1,'
          '"year":1994,"replayGain":null,"played":""}',
      '8':
          '{"id":"8","parent":"3","isDir":false,"title":"Song 4",'
          '"album":"Album 1994","artist":"Artist 1994","track":2,"year":1994,'
          '"genre":"Drum & Bass","size":24606,"duration":3,"bitRate":56,'
          '"isVideo":false,"playCount":0,"albumId":"0","artistId":"1",'
          '"type":"music"}',
      '5':
          '{"id":"5","parent":"3","isDir":false,"title":"Song 3",'
          '"album":"Album 1994","artist":"Artist 1994","track":1,"year":1994,'
          '"duration":3,"playCount":0,"albumId":"0","type":"music"}',
    };
    final reads = <String, _Call>{
      'songsByGenre': (c) => c.getSongsByGenre('Drum & Bass'),
      'randomSongs': (c) => c.getRandomSongs(toYear: 1999),
      'searchResult3': (c) => c.getAllSongsPage(size: 6),
    };
    for (final MapEntry(:key, value: call) in reads.entries) {
      final list = entries.values.join(',');
      final (client, _) = clientFor([(200, ok(',"$key":{"song":[$list]}'))]);
      final songs = await call(client) as List<Song>;
      expect(songs.map((song) => song.id), entries.keys, reason: key);
    }
  });

  test('reads the end of a list', () async {
    // Past the end: Navidrome and Airsonic leave the list out, gonic sends [].
    for (final payload in [',"albumList2":{}', ',"albumList2":{"album":[]}']) {
      expect(
        await clientFor([(200, ok(payload))]).$1
            .getAlbums(const NewestAlbums()),
        isEmpty,
      );
    }
    final found = await clientFor([(200, ok(',"searchResult3":{}'))]).$1
        .search('a');
    expect([found.artists, found.albums, found.songs], everyElement(isEmpty));
  });

  test('the new reads are retried and count as library traffic', () async {
    for (final (payload, call) in <(String, _Call)>[
      (',"genres":{}', (c) => c.getGenres()),
      (',"songsByGenre":{}', (c) => c.getSongsByGenre('Rock')),
    ]) {
      final (client, requests) = clientFor([(503, '{}'), (200, ok(payload))]);
      await call(client);
      expect(requests, hasLength(2));
      expect(
        networkUsageCategoryForSubsonicPath(requests.first.path),
        NetworkUsageCategory.librarySync,
      );
    }
  });
}
