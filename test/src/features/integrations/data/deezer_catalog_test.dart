import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/deezer_api_client.dart';
import 'package:navis/src/features/integrations/data/deezer_cache.dart';
import 'package:navis/src/features/integrations/data/deezer_catalog.dart';
import 'package:navis/src/features/integrations/data/integration_json_cache.dart';
import 'package:navis/src/providers/app_providers.dart';

class _FakeDeezer extends DeezerApiClient {
  new() : super(dio: Dio());

  final List<String> calls = <String>[];
  final List<bool> relatedRetryQuota = <bool>[];
  final List<bool> trackRetryQuota = <bool>[];
  Exception? error;

  @override
  Future<DeezerArtist?> getArtist(
    int artistId, {
    CancelToken? cancelToken,
  }) async {
    calls.add('artist/$artistId');
    if (error case final error?) throw error;
    return artistId == 404
        ? null
        : DeezerArtist(id: artistId, name: 'Artist', fanCount: 4100000);
  }

  @override
  Future<List<DeezerArtist>> getRelatedArtists(
    int artistId, {
    int limit = 20,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) async {
    calls.add('artist/$artistId/related?limit=$limit');
    relatedRetryQuota.add(retryQuota);
    return const [DeezerArtist(id: 2, name: 'Related')];
  }

  @override
  Future<List<DeezerAlbum>> getArtistAlbums(
    int artistId, {
    int limit = 100,
    CancelToken? cancelToken,
    bool background = false,
  }) async {
    calls.add('artist/$artistId/albums?limit=$limit${_mark(background)}');
    return const [DeezerAlbum(id: 9, title: 'Ambitions', recordType: 'album')];
  }

  @override
  Future<List<DeezerTrack>> searchTracks(
    String query, {
    int limit = 100,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) async {
    calls.add('search/track?q=$query&limit=$limit');
    if (error case final error?) throw error;
    return const [
      DeezerTrack(
        id: 3135556,
        title: 'Hello',
        artist: DeezerArtist(id: 75798, name: 'Adele'),
        rank: 900000,
      ),
    ];
  }

  @override
  Future<List<DeezerArtist>> searchArtists(
    String name, {
    int limit = 25,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) async {
    calls.add('search/artist?q=$name&limit=$limit');
    return const [DeezerArtist(id: 75798, name: 'Adele')];
  }

  @override
  Future<List<DeezerAlbum>> searchAlbums(
    String query, {
    int limit = 25,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) async {
    calls.add('search/album?q=$query&limit=$limit');
    return const [
      DeezerAlbum(
        id: 302127,
        title: '25',
        artist: DeezerArtist(id: 75798, name: 'Adele'),
      ),
    ];
  }

  @override
  Future<DeezerTrack?> getTrack(
    int id, {
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) async {
    calls.add('track/$id${_mark(background)}');
    trackRetryQuota.add(retryQuota);
    return DeezerTrack(
      id: id,
      title: 'Dracula',
      artist: const DeezerArtist(id: 7, name: 'Tame Impala'),
      bpm: 118,
    );
  }

  @override
  Future<List<DeezerTrack>> getArtistTopTracks(
    int artistId, {
    int limit = 50,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) async {
    calls.add('artist/$artistId/top?limit=$limit${_mark(background)}');
    return [
      for (var i = 0; i < limit; i++)
        DeezerTrack(
          id: 100 + i,
          title: 'Top $i',
          artist: DeezerArtist(id: artistId, name: 'Artist'),
        ),
    ];
  }

  @override
  Future<List<DeezerTrack>> getChartTracks({
    int limit = 100,
    CancelToken? cancelToken,
    bool background = false,
  }) async {
    calls.add('chart/0/tracks?limit=$limit${_mark(background)}');
    return const [
      DeezerTrack(
        id: 1,
        title: 'Dracula',
        artist: DeezerArtist(id: 7, name: 'Tame Impala'),
      ),
    ];
  }
}

class _Scope extends Notifier<String?> {
  @override
  String? build() => 'account-1';

  // ignore: use_setters_to_change_properties // a test hook, not a property
  void change(String? value) => state = value;
}

final _scopeProvider = NotifierProvider<_Scope, String?>(_Scope.new);

String _mark(bool background) => background ? ' (background)' : '';

void main() {
  late Directory root;
  late DateTime now;
  late _FakeDeezer deezer;
  late DeezerCatalog catalog;

  setUp(() {
    root = Directory.systemTemp.createTempSync('deezer_catalog_');
    now = DateTime.utc(2026, 10, 5);
    deezer = _FakeDeezer();
    catalog = DeezerCatalog(
      client: deezer,
      cache: IntegrationJsonCache(
        readRootDirectory: () async => root,
        now: () => now,
      ),
      now: () => now,
    );
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('artist details and related artists are kept for 7 days', () async {
    expect((await catalog.artist(1))?.fanCount, 4100000);
    expect((await catalog.relatedArtists(1)).single.name, 'Related');
    now = now.add(const Duration(days: 6, hours: 23));
    expect((await catalog.artist(1))?.fanCount, 4100000);
    expect((await catalog.relatedArtists(1)).single.name, 'Related');
    expect(deezer.calls, ['artist/1', 'artist/1/related?limit=20']);

    now = now.add(const Duration(hours: 1));
    await catalog.artist(1);
    await catalog.relatedArtists(1);
    expect(deezer.calls, hasLength(4));
  });

  test('related artists ask with the quota retry unless told not to', () async {
    await catalog.relatedArtists(10);
    await catalog.relatedArtists(11, retryQuota: false);
    expect(deezer.relatedRetryQuota, [true, false]);
  });

  test("an artist's albums are kept for 24 hours", () async {
    expect((await catalog.artistAlbums(1)).single.title, 'Ambitions');
    now = now.add(const Duration(hours: 23));
    await catalog.artistAlbums(1);
    expect(deezer.calls, ['artist/1/albums?limit=100']);

    now = now.add(const Duration(hours: 1));
    await catalog.artistAlbums(1);
    expect(deezer.calls, hasLength(2));
  });

  test("an artist's first releases are kept for 24 hours apart", () async {
    await catalog.artistAlbums(1);
    expect((await catalog.recentArtistAlbums(1)).single.title, 'Ambitions');
    now = now.add(const Duration(hours: 23));
    await catalog.recentArtistAlbums(1);
    expect(deezer.calls, [
      'artist/1/albums?limit=100',
      'artist/1/albums?limit=5',
    ]);

    now = now.add(const Duration(hours: 1));
    await catalog.recentArtistAlbums(1);
    expect(deezer.calls, hasLength(3));
  });

  test('first releases and the chart can be read in the background', () async {
    await catalog.recentArtistAlbums(1, background: true);
    await catalog.chartTracks(background: true);
    await catalog.artistAlbums(2);
    expect(deezer.calls, [
      'artist/1/albums?limit=5 (background)',
      'chart/0/tracks?limit=100 (background)',
      'artist/2/albums?limit=100',
    ]);
  });

  test('the chart is kept for 6 hours', () async {
    expect((await catalog.chartTracks()).single.artist.name, 'Tame Impala');
    now = now.add(const Duration(hours: 5, minutes: 59));
    await catalog.chartTracks();
    expect(deezer.calls, ['chart/0/tracks?limit=100']);

    now = now.add(const Duration(minutes: 1));
    await catalog.chartTracks();
    expect(deezer.calls, hasLength(2));
  });

  test('a track is kept for 30 days', () async {
    expect((await catalog.track(5, retryQuota: false))?.bpm, 118);
    expect(deezer.trackRetryQuota, [false]);
    now = now.add(const Duration(days: 29, hours: 23));
    expect((await catalog.track(5))?.bpm, 118);
    expect(deezer.calls, ['track/5']);

    now = now.add(const Duration(hours: 1));
    await catalog.track(5, background: true);
    expect(deezer.calls, ['track/5', 'track/5 (background)']);
  });

  test('the top five is asked with limit 5 and kept 24 hours apart', () async {
    final top = await catalog.artistTopFive(7, background: true);
    expect(top.map((t) => t.id), [100, 101, 102, 103, 104]);
    now = now.add(const Duration(hours: 23, minutes: 59));
    await catalog.artistTopFive(7);
    expect(deezer.calls, ['artist/7/top?limit=5 (background)']);

    now = now.add(const Duration(minutes: 1));
    await catalog.artistTopFive(7);
    expect(deezer.calls, hasLength(2));
    expect(
      DeezerCache.artistTopFiveNamespace,
      isNot(DeezerCache.artistTopTracksNamespace),
    );
  });

  test('search results are kept 10 minutes per query, ignoring case', () async {
    final tracks = await catalog.searchTracks('Hello');
    expect(tracks.single.artist.name, 'Adele');
    expect((await catalog.searchArtists('Hello')).single.name, 'Adele');
    final albums = await catalog.searchAlbums('Hello');
    expect(albums.single.artist?.name, 'Adele');
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await catalog.searchTracks('  hello ');
    await catalog.searchArtists('HELLO');
    await catalog.searchAlbums('hello');
    expect(deezer.calls, [
      'search/track?q=Hello&limit=25',
      'search/artist?q=Hello&limit=25',
      'search/album?q=Hello&limit=25',
    ]);

    now = now.add(const Duration(seconds: 1));
    await catalog.searchTracks('hello');
    expect(deezer.calls, hasLength(4));
    await catalog.searchTracks('hello again');
    expect(deezer.calls, hasLength(5));
  });

  test('an account change drops the searches kept in memory', () async {
    final container = ProviderContainer(
      overrides: [
        deezerApiClientProvider.overrideWithValue(deezer),
        integrationJsonCacheProvider.overrideWithValue(
          IntegrationJsonCache(readRootDirectory: () async => root),
        ),
        integrationAccountScopeProvider.overrideWith(
          (ref) => ref.watch(_scopeProvider),
        ),
      ],
    );
    addTearDown(container.dispose);
    final first = container.read(deezerCatalogProvider);
    await first.searchTracks('hello');
    await first.searchTracks('hello');
    expect(deezer.calls, hasLength(1));

    container.read(_scopeProvider.notifier).change(null);
    final second = container.read(deezerCatalogProvider);
    expect(second, isNot(same(first)));
    await second.searchTracks('hello');
    expect(deezer.calls, hasLength(2));
  });

  test('typed queries are never written to disk', () async {
    await catalog.searchTracks('private query');
    await catalog.searchArtists('private query');
    await catalog.searchAlbums('private query');
    final files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.readAsStringSync().contains('private query'));
    expect(files, isEmpty);
    expect(
      root.listSync(recursive: true).map((entity) => entity.path),
      everyElement(isNot(contains('search'))),
    );
  });

  test('the kept answer is per limit', () async {
    await catalog.searchTracks('hello', limit: 5);
    await catalog.searchTracks('hello', limit: 5);
    await catalog.searchTracks('hello', limit: 10);
    expect(deezer.calls, [
      'search/track?q=hello&limit=5',
      'search/track?q=hello&limit=10',
    ]);
  });

  test('a failed search is not cached', () async {
    deezer.error = const DeezerApiException(code: 4);
    await expectLater(
      catalog.searchTracks('hello'),
      throwsA(isA<DeezerApiException>()),
    );
    deezer.error = null;
    expect(await catalog.searchTracks('hello'), hasLength(1));
  });

  test('"not on Deezer" is cached too', () async {
    expect(await catalog.artist(404), isNull);
    expect(await catalog.artist(404), isNull);
    expect(deezer.calls, ['artist/404']);
  });

  test('a failed request is not cached', () async {
    deezer.error = const DeezerApiException(code: 4);
    await expectLater(catalog.artist(1), throwsA(isA<DeezerApiException>()));

    deezer.error = null;
    expect((await catalog.artist(1))?.fanCount, 4100000);
    expect(deezer.calls, ['artist/1', 'artist/1']);
  });
}
