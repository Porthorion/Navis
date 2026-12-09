import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/test_database.dart';

/// The real By Decade and On This Day providers over an in-memory database.
void main() {
  late NavisDatabase database;
  late ProviderContainer container;

  Future<void> album(String id, int year) => database
      .into(database.albumsTable)
      .insert(AlbumsTableCompanion.insert(id: id, name: id, year: Value(year)));

  ProviderContainer containerWith(
    Stream<({Set<String> albumIds, Set<String> artistIds})> downloaded,
  ) {
    final created = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [
          downloadedContentIdsProvider.overrideWith((ref) => downloaded),
        ],
      ),
    );
    addTearDown(created.dispose);
    return created;
  }

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  group('By Decade, Downloaded', () {
    setUp(() async {
      await album('a', 1995);
      await album('b', 2012);
      await album('c', 2015);
      await album('d', 2016);
    });

    test('counts and lists only downloaded albums', () async {
      container = containerWith(
        Stream.value((
          albumIds: <String>{'a', 'c', 'd'},
          artistIds: <String>{},
        )),
      );
      const filters = (likedOnly: false, downloadedOnly: true);
      final decades = homeAlbumDecadesProvider(filters);
      container.listen(decades, (_, _) {});
      expect(await container.read(decades.future), <HomeDecade>[
        (decade: 1990, count: 1),
        (decade: 2010, count: 2),
      ]);

      const key = (decade: 2010, likedOnly: false, downloadedOnly: true);
      final inDecade = homeAlbumsInDecadeProvider(key);
      container.listen(inDecade, (_, _) {});
      final albums = await container.read(inDecade.future);
      expect(albums.map((a) => a.id), <String>['c', 'd']);
    });

    test('stays loading, not empty, until the downloaded ids arrive', () async {
      final ids =
          StreamController<({Set<String> albumIds, Set<String> artistIds})>();
      addTearDown(ids.close);
      container = containerWith(ids.stream);
      final decades = homeAlbumDecadesProvider((
        likedOnly: false,
        downloadedOnly: true,
      ));
      container.listen(decades, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      expect(container.read(decades).isLoading, isTrue);

      ids.add((albumIds: <String>{'b'}, artistIds: <String>{}));
      expect(await container.read(decades.future), <HomeDecade>[
        (decade: 2010, count: 1),
      ]);
    });

    test('without the filter every decade counts', () async {
      container = containerWith(const Stream.empty());
      final decades = homeAlbumDecadesProvider((
        likedOnly: false,
        downloadedOnly: false,
      ));
      container.listen(decades, (_, _) {});
      expect((await container.read(decades.future)).map((d) => d.count), <int>[
        1,
        3,
      ]);
    });
  });

  group('On This Day', () {
    test('keeps every play of the window, so Liked finds old stars', () async {
      final centre = DateTime.now().subtract(const Duration(days: 365));
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        for (var i = 0; i < 60; i++)
          SongsTableCompanion.insert(
            id: 's$i',
            title: 'Song $i',
            // The five oldest plays are the liked ones.
            starred: Value(i >= 55 ? DateTime.utc(2026) : null),
          ),
      ]);
      for (var i = 0; i < 60; i++) {
        await database
            .into(database.playHistoryTable)
            .insert(
              PlayHistoryTableCompanion.insert(
                songId: 's$i',
                playedAt: centre.subtract(Duration(minutes: i)),
              ),
            );
      }
      container = containerWith(const Stream.empty());
      container.listen(homeOnThisDayProvider, (_, _) {});
      final plays = await container.read(homeOnThisDayProvider.future);

      expect(plays, hasLength(60));
      final liked = homeOnThisDayPicks(plays, likedOnly: true);
      expect(liked.map((p) => p.song.id), <String>[
        's55',
        's56',
        's57',
        's58',
        's59',
      ]);
      final downloaded = homeOnThisDayPicks(
        plays,
        likedOnly: false,
        downloadedIds: <String>{'s58', 's3'},
      );
      expect(downloaded.map((p) => p.song.id), <String>['s3', 's58']);
      expect(homeOnThisDayPicks(plays, likedOnly: false), hasLength(5));
    }, skip: !sqliteAvailable);
  });
}
