import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/album_query.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/music_source.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/api/sync_request_scope.dart';

import '../../support/fake_music_source.dart';
import '../../support/subsonic_answers.dart';

const _song = Song(id: 's', title: 'T', artist: 'A');
final _at = DateTime.utc(2026);

/// Every member of [MusicSource] with the request it sends; null for the
/// members that send none.
final _members =
    <
      String,
      (
        Object? Function(MusicSource source) call,
        (String, Map<String, Object?>)? request,
      )
    >{
      'features': ((s) => s.features, null),
      'ping': ((s) => s.ping(), ('ping', {})),
      'getLibraries': ((s) => s.getLibraries(), ('getMusicFolders', {})),
      'getArtists': (
        (s) => s.getArtists(libraryId: '1'),
        ('getArtists', {'musicFolderId': '1'}),
      ),
      'getArtist': ((s) => s.getArtist('a'), ('getArtist', {'id': 'a'})),
      'getAlbum': ((s) => s.getAlbum('a'), ('getAlbum', {'id': 'a'})),
      'getSong': ((s) => s.getSong('s'), ('getSong', {'id': 's'})),
      'getAlbums': (
        (s) => s.getAlbums(const NewestAlbums(), size: 5, offset: 2),
        ('getAlbumList2', {'type': 'newest', 'size': 5, 'offset': 2}),
      ),
      'getGenres': ((s) => s.getGenres(), ('getGenres', {})),
      'getSongsByGenre': (
        (s) => s.getSongsByGenre('Rock'),
        ('getSongsByGenre', {'genre': 'Rock', 'count': 20, 'offset': 0}),
      ),
      'getRandomSongs': (
        (s) => s.getRandomSongs(size: 3),
        ('getRandomSongs', {'size': 3}),
      ),
      'search': (
        (s) => s.search('q', artistCount: 1, albumCount: 2, songCount: 3),
        (
          'search3',
          {
            'query': 'q',
            'artistCount': 1,
            'albumCount': 2,
            'songCount': 3,
            'artistOffset': 0,
            'albumOffset': 0,
            'songOffset': 0,
          },
        ),
      ),
      'getAllSongsPage': (
        (s) => s.getAllSongsPage(size: 7, offset: 14),
        (
          'search3',
          {
            'query': '',
            'artistCount': 0,
            'albumCount': 0,
            'songCount': 7,
            'artistOffset': 0,
            'albumOffset': 0,
            'songOffset': 14,
          },
        ),
      ),
      'getFavourites': (
        (s) => s.getFavourites(libraryId: '1'),
        ('getStarred2', {'musicFolderId': '1'}),
      ),
      'setFavourite': (
        (s) => s.setFavourite('a', ItemKind.artist, true),
        ('star', {'artistId': 'a'}),
      ),
      'rate': (
        (s) => s.rate('s', ItemKind.song, 5),
        ('setRating', {'id': 's', 'rating': 5}),
      ),
      'getSimilar': (
        (s) => s.getSimilar('s', count: 4),
        ('getSimilarSongs2', {'id': 's', 'count': 4}),
      ),
      'getLyricsBySongId': (
        (s) => s.getLyricsBySongId('s'),
        ('getLyricsBySongId', {'id': 's'}),
      ),
      'getLyrics': (
        (s) => s.getLyrics(artist: _song.artist, title: _song.title),
        ('getLyrics', {'artist': 'A', 'title': 'T'}),
      ),
      'getArtistInfo': (
        (s) => s.getArtistInfo('a'),
        ('getArtistInfo2', {'id': 'a'}),
      ),
      'getAlbumInfo': (
        (s) => s.getAlbumInfo('a'),
        ('getAlbumInfo2', {'id': 'a'}),
      ),
      'getPlaylists': ((s) => s.getPlaylists(), ('getPlaylists', {})),
      'getPlaylist': ((s) => s.getPlaylist('p'), ('getPlaylist', {'id': 'p'})),
      'createPlaylist': (
        (s) => s.createPlaylist('n', songIds: ['s']),
        (
          'createPlaylist',
          {
            'name': 'n',
            'songId': ['s'],
          },
        ),
      ),
      'renamePlaylist': (
        (s) => s.renamePlaylist('p', 'n'),
        ('updatePlaylist', {'playlistId': 'p', 'name': 'n'}),
      ),
      'addToPlaylist': (
        (s) => s.addToPlaylist('p', ['s']),
        (
          'updatePlaylist',
          {
            'playlistId': 'p',
            'songIdToAdd': ['s'],
          },
        ),
      ),
      'removeFromPlaylist': (
        (s) => s.removeFromPlaylist('p', [2]),
        (
          'updatePlaylist',
          {
            'playlistId': 'p',
            'songIndexToRemove': [2],
          },
        ),
      ),
      'replacePlaylistSongs': (
        (s) => s.replacePlaylistSongs(playlistId: 'p', songIds: ['s']),
        (
          'createPlaylist',
          {
            'playlistId': 'p',
            'songId': ['s'],
          },
        ),
      ),
      'deletePlaylist': (
        (s) => s.deletePlaylist('p'),
        ('deletePlaylist', {'id': 'p'}),
      ),
      'reportPlayback': (
        (s) => s.reportPlayback('s', PlaybackEvent.played, at: _at),
        (
          'scrobble',
          {'id': 's', 'submission': true, 'time': _at.millisecondsSinceEpoch},
        ),
      ),
      'streamUri': ((s) => s.streamUri('s'), null),
      'originalUri': ((s) => s.originalUri('s'), null),
      'artworkUri': ((s) => s.artworkUri('c'), null),
      'mediaHeaders': ((s) => s.mediaHeaders, null),
      'close': ((s) => s.close(), null),
    };

// One answer that every read above accepts.
final _everything = ok(
  ',"musicFolders":{},"artists":{},"artist":{"id":"a","name":"A"},'
  '"album":{"id":"a","name":"A","songCount":0},"song":{"id":"s","title":"T"},'
  '"albumList2":{},"genres":{},"songsByGenre":{},"randomSongs":{},'
  '"searchResult3":{},"starred2":{},"playlists":{},'
  '"playlist":{"id":"p","name":"P","songCount":0}',
);

// Without the sign-in parameters the interceptor adds.
Map<String, Object?> _own(RequestOptions request) => {
  ...request.queryParameters,
}..removeWhere((key, _) => const {'u', 't', 's', 'v', 'c', 'f'}.contains(key));

void main() {
  test('the table names every member of the interface', () {
    final source = File('lib/src/api/music_source.dart').readAsStringSync();
    final body = source
        .substring(source.indexOf('interface class MusicSource'))
        .replaceAll(RegExp('//.*'), '');
    final declared = RegExp(r'(?:\bget\s+(\w+)|\b(\w+)\()[^;]*;')
        .allMatches(body)
        .map((m) => m[1] ?? m[2]!)
        .toSet();
    expect(declared, _members.keys.toSet());
  });

  test('every member sends its request', () async {
    for (final MapEntry(key: name, value: (call, request))
        in _members.entries) {
      if (request == null) continue;
      final (client, requests) = clientFor([(200, _everything)]);
      await (call(client) as Future<Object?>);
      final (path, parameters) = request;
      expect(requests.single.path, '/rest/$path.view', reason: name);
      expect(_own(requests.single), parameters, reason: name);
    }
  });

  test('the other variants of the wrappers', () async {
    final (client, requests) = clientFor([(200, _everything)]);
    final MusicSource source = client;
    await source.setFavourite('s', ItemKind.song, false);
    await source.setFavourite('a', ItemKind.album, true);
    await source.reportPlayback('s', PlaybackEvent.started, at: _at);
    expect(requests.map((r) => r.path), [
      '/rest/unstar.view',
      '/rest/star.view',
      '/rest/scrobble.view',
    ]);
    expect(requests.map(_own), [
      {'id': 's'},
      {'albumId': 'a'},
      {'id': 's', 'submission': false, 'time': _at.millisecondsSinceEpoch},
    ]);
  });

  test('the wrappers pass the cancel token on', () async {
    final (client, requests) = clientFor([(200, _everything)]);
    final MusicSource source = client;
    final cancelled = CancelToken()..cancel();
    for (final (name, call) in <(String, Future<Object?> Function())>[
      ('getLibraries', () => source.getLibraries(cancelToken: cancelled)),
      ('getFavourites', () => source.getFavourites(cancelToken: cancelled)),
      (
        'setFavourite on',
        () => source.setFavourite(
          's',
          ItemKind.song,
          true,
          cancelToken: cancelled,
        ),
      ),
      (
        'setFavourite off',
        () => source.setFavourite(
          's',
          ItemKind.song,
          false,
          cancelToken: cancelled,
        ),
      ),
      (
        'rate',
        () => source.rate('s', ItemKind.song, 1, cancelToken: cancelled),
      ),
      ('getSimilar', () => source.getSimilar('s', cancelToken: cancelled)),
      (
        'getArtistInfo',
        () => source.getArtistInfo('a', cancelToken: cancelled),
      ),
      ('getAlbumInfo', () => source.getAlbumInfo('a', cancelToken: cancelled)),
      (
        'renamePlaylist',
        () => source.renamePlaylist('p', 'n', cancelToken: cancelled),
      ),
      (
        'addToPlaylist',
        () => source.addToPlaylist('p', ['s'], cancelToken: cancelled),
      ),
      (
        'removeFromPlaylist',
        () => source.removeFromPlaylist('p', [0], cancelToken: cancelled),
      ),
      (
        'reportPlayback',
        () => source.reportPlayback(
          's',
          PlaybackEvent.played,
          cancelToken: cancelled,
        ),
      ),
    ]) {
      await expectLater(
        call(),
        throwsA(isA<SubsonicConnectionException>()),
        reason: name,
      );
    }
    expect(requests, isEmpty);
  });

  test('addresses are built without a request', () async {
    final (client, requests) = clientFor([(200, _everything)]);
    final MusicSource source = client;
    final stream = await source.streamUri(
      's',
      maxBitRate: 96,
      format: 'opus',
      offsetSeconds: 30,
    );
    expect(stream.path, '/rest/stream.view');
    expect(stream.queryParameters, containsPair('id', 's'));
    expect(stream.queryParameters, containsPair('maxBitRate', '96'));
    expect(stream.queryParameters, containsPair('format', 'opus'));
    expect(stream.queryParameters, containsPair('timeOffset', '30'));
    final original = await source.originalUri('s');
    expect(original.path, '/rest/download.view');
    expect(original.queryParameters, containsPair('id', 's'));
    final art = source.artworkUri('c', size: 300);
    expect(art.path, '/rest/getCoverArt.view');
    expect(art.queryParameters, containsPair('id', 'c'));
    expect(art.queryParameters, containsPair('size', '300'));
    expect(source.mediaHeaders, isEmpty);
    expect(source.features, const SourceFeatures());
    expect(requests, isEmpty);
  });

  group('unsupported', () {
    Matcher unsupported(SourceCall call) => allOf(
      isA<SourceUnsupportedException>().having((e) => e.call, 'call', call),
      isNot(isA<SubsonicNotFoundException>()),
      isNot(isA<SubsonicApiException>()),
    );

    const none = SourceFeatures(
      genres: Support.no,
      libraries: Support.no,
      allSongs: Support.no,
      similarSongs: Support.no,
      lyricsById: Support.no,
      albumRatings: Support.no,
    );
    final guarded = <(String, SourceCall)>[
      ('getGenres', SourceCall.genres),
      ('getSongsByGenre', SourceCall.songsByGenre),
      ('getLibraries', SourceCall.libraries),
      ('getAllSongsPage', SourceCall.allSongs),
      ('getSimilar', SourceCall.similarSongs),
      ('getLyricsBySongId', SourceCall.lyricsById),
    ];

    test('a "no" sends nothing', () async {
      final (client, requests) = clientFor([
        (200, _everything),
      ], readFeatures: () => none);
      for (final (name, call) in guarded) {
        await expectLater(
          _members[name]!.$1(client) as Future<Object?>,
          throwsA(unsupported(call)),
          reason: name,
        );
      }
      expect(requests, isEmpty);
    });

    test('an "unknown" is asked', () async {
      final (client, requests) = clientFor([(200, _everything)]);
      for (final (name, _) in guarded) {
        await (_members[name]!.$1(client) as Future<Object?>);
      }
      expect(requests, hasLength(guarded.length));
    });

    test('an album is rated only where the server is known to', () async {
      for (final ratings in [Support.unknown, Support.no]) {
        final (client, requests) = clientFor([
          (200, _everything),
        ], readFeatures: () => SourceFeatures(albumRatings: ratings));
        await expectLater(
          client.rate('a', ItemKind.album, 3),
          throwsA(unsupported(SourceCall.albumRating)),
        );
        expect(requests, isEmpty);
        await client.rate('s', ItemKind.song, 0);
        await client.rate('r', ItemKind.artist, 5);
        expect(requests, hasLength(2));
      }
      final (client, requests) = clientFor([
        (200, _everything),
      ], readFeatures: () => const SourceFeatures(albumRatings: Support.yes));
      await client.rate('a', ItemKind.album, 3);
      expect(_own(requests.single), {'id': 'a', 'rating': 3});
    });

    test('stars outside 0 to 5 are refused', () async {
      final (client, requests) = clientFor([(200, _everything)]);
      for (final stars in [-1, 6]) {
        await expectLater(
          client.rate('s', ItemKind.song, stars),
          throwsArgumentError,
        );
      }
      expect(requests, isEmpty);
    });
  });

  group('learning "no"', () {
    final learners =
        <String, (Future<Object?> Function(MusicSource), SourceCall)>{
          'getGenres': ((s) => s.getGenres(), SourceCall.genres),
          'getLibraries': ((s) => s.getLibraries(), SourceCall.libraries),
        };
    // Whether the refusal can mean that the method does not exist.
    final refusals = <String, ((int, String), bool)>{
      'bare 404': ((404, '{}'), true),
      '501': ((501, '{}'), true),
      'code 70': ((200, failed(70)), true),
      'code 70 in a 404': ((404, failed(70)), true),
      '403': ((403, '{}'), false),
      '500': ((500, '{}'), false),
      'timeout': ((0, ''), false),
      'code 40': ((200, failed(40)), false),
    };

    for (final MapEntry(key: name, value: (call, sourceCall))
        in learners.entries) {
      for (final MapEntry(key: refusal, value: (answer, asks))
          in refusals.entries) {
        for (final pingWorks in [true, false]) {
          test('$name, $refusal, ping ${pingWorks ? 'ok' : 'fails'}', () async {
            final learned = <SourceCall>[];
            final (client, requests) = clientFor(
              [answer],
              ping: pingWorks ? (200, ok('')) : (500, '{}'),
              onUnsupported: learned.add,
            );
            Object? error;
            try {
              await call(client);
            } on SubsonicException catch (e) {
              error = e;
            }
            final pings = requests.where((r) => r.path.endsWith('/ping.view'));
            expect(pings, hasLength(asks ? 1 : 0));
            // Asked again after a ping that works, before it is believed.
            if (asks) {
              expect(requests.length - pings.length, pingWorks ? 2 : 1);
            }
            for (final ping in pings) {
              expect(ping.uri.origin, requests.first.uri.origin);
              expect(ping.baseUrl, requests.first.baseUrl);
            }
            if (asks && pingWorks) {
              expect(error, isA<SourceUnsupportedException>());
              expect(learned, [sourceCall]);
            } else {
              expect(error, isNot(isA<SourceUnsupportedException>()));
              if (asks) {
                // The refusal itself, not what the ping failed with.
                expect(
                  (error! as SubsonicApiException).code,
                  refusal == '501' ? 501 : 70,
                );
                if (refusal == 'bare 404') {
                  expect(error, isA<SubsonicEndpointNotFoundException>());
                }
              }
              expect(learned, isEmpty);
            }
          });
        }
      }

      test('$name never pings once cancelled', () async {
        final cancel = CancelToken();
        final learned = <SourceCall>[];
        final (client, requests) = clientFor(
          [(404, '{}')],
          ping: (200, ok('')),
          onUnsupported: learned.add,
        );
        // Cancelled while the request is on its way.
        final Future<Object?> result = name == 'getGenres'
            ? client.getGenres(cancelToken: cancel)
            : client.getLibraries(cancelToken: cancel);
        cancel.cancel();
        await expectLater(result, throwsA(isA<SubsonicException>()));
        expect(requests.where((r) => r.path.endsWith('/ping.view')), isEmpty);
        expect(learned, isEmpty);
      });
    }

    test('a server that is back after the ping answers', () async {
      for (final (call, _) in learners.values) {
        final learned = <SourceCall>[];
        final (client, requests) = clientFor([
          (404, '{}'),
          (200, ok('')),
          (200, _everything),
        ], onUnsupported: learned.add);
        await call(client);
        expect(requests, hasLength(3));
        expect(learned, isEmpty);
      }
    });

    test('another failure after the ping learns nothing', () async {
      final learned = <SourceCall>[];
      final (client, _) = clientFor([
        (404, '{}'),
        (200, ok('')),
        (403, '{}'),
      ], onUnsupported: learned.add);
      await expectLater(
        client.getGenres(),
        throwsA(isA<SubsonicApiException>().having((e) => e.code, 'code', 403)),
      );
      expect(learned, isEmpty);
    });

    test('inside a sync nothing is asked, so its limits hold', () async {
      final learned = <SourceCall>[];
      final (client, requests) = clientFor(
        [(404, '{}')],
        ping: (200, ok('')),
        onUnsupported: learned.add,
      );
      final scope = SyncRequestScope(
        allowedEndpoints: const {'getGenres'},
        maxRequests: 1,
        maxNewestPages: 0,
        maxAlbumHydrations: 0,
        maxResponseBytes: null,
        maxTotalBytes: null,
        maxConcurrency: 1,
        maxDuration: const Duration(minutes: 1),
        canRequest: () => true,
      );
      await expectLater(
        scope.run(client.getGenres),
        throwsA(isA<SubsonicEndpointNotFoundException>()),
      );
      expect(requests, hasLength(1));
      expect(scope.stopped, isNull);
      expect(learned, isEmpty);
    });

    test('a cancelled ping leaves the refusal and learns nothing', () async {
      final cancel = CancelToken();
      final learned = <SourceCall>[];
      final (client, requests) = clientFor(
        [(404, '{}')],
        ping: (200, ok('')),
        onRequest: (request) {
          if (request.path.endsWith('/ping.view')) cancel.cancel();
        },
        onUnsupported: learned.add,
      );
      await expectLater(
        client.getGenres(cancelToken: cancel),
        throwsA(isA<SubsonicEndpointNotFoundException>()),
      );
      expect(requests, hasLength(2));
      expect(learned, isEmpty);
    });

    test('a call with an id, a genre or a library learns nothing', () async {
      final learned = <SourceCall>[];
      final (client, requests) = clientFor(
        [(404, '{}')],
        ping: (200, ok('')),
        onUnsupported: learned.add,
      );
      for (final call in <Future<Object?> Function()>[
        () => client.getSongsByGenre('Rock'),
        () => client.getAlbums(const AlbumsByGenre('Rock')),
        () => client.getRandomSongs(libraryId: '1'),
        () => client.getFavourites(libraryId: '1'),
        () => client.getArtists(libraryId: '1'),
        () => client.getArtist('a'),
      ]) {
        await expectLater(call(), throwsA(isA<SubsonicNotFoundException>()));
      }
      expect(requests.where((r) => r.path.endsWith('/ping.view')), isEmpty);
      expect(learned, isEmpty);
    });

    test('getMusicFolders itself learns nothing', () async {
      final (client, requests) = clientFor([(404, '{}')], ping: (200, ok('')));
      await expectLater(
        client.getMusicFolders(),
        throwsA(isA<SubsonicEndpointNotFoundException>()),
      );
      expect(requests, hasLength(1));
    });
  });

  test('a fake throws unsupported for every member it does not set up', () {
    final MusicSource fake = FakeMusicSource();
    for (final MapEntry(key: name, value: (call, _)) in _members.entries) {
      expect(
        () => call(fake),
        throwsA(isA<SourceUnsupportedException>()),
        reason: name,
      );
    }
  });
}
