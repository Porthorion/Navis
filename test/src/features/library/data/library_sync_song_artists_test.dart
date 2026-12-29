import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/library/data/provisional_search_songs.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/test_database.dart';

const _one = ArtistRef(id: 'artist-1', name: 'Artist 1');
const _guest = ArtistRef(id: 'artist-2', name: 'Tyler, The Creator');

void main() {
  late NavisDatabase database;
  late ServerConfigRepository repository;
  late FakeLibrarySyncApi api;

  List<Song> songs([List<ArtistRef>? artists = const [_one, _guest]]) => [
    for (var n = 1; n <= 9; n++)
      Song(
        id: 'song-$n',
        title: 'Song $n',
        albumId: 'album-$n',
        artistId: 'artist-1',
        artists: artists,
      ),
  ];

  setUp(() async {
    database = NavisDatabase(NativeDatabase.memory());
    repository = await seedSyncSession(database);
    api = FakeLibrarySyncApi();
    api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
    api.fastPathPages[0] = List<Album>.generate(
      9,
      (index) => Album(
        id: 'album-${index + 1}',
        name: 'Album ${index + 1}',
        artist: 'Artist 1',
        artistId: 'artist-1',
        songCount: 1,
      ),
    );
    for (final song in songs()) {
      api.albumDetails[song.albumId!] = Album(
        id: song.albumId!,
        name: 'Album',
        songs: [song],
      );
    }
  });
  tearDown(() => database.close());

  Future<void> repair() => serialDriftEngine(
    api: api,
    database: database,
    repository: repository,
  ).executeSyncPlan(syncPlanForTest(LibrarySyncPlanKind.fullRepair));

  Future<List<ArtistRef>?> stored(String id) async => (await (database.select(
    database.songsTable,
  )..where((t) => t.id.equals(id))).getSingle()).artists;

  List<String> detailCalls() =>
      api.calls.where((c) => c.startsWith('getAlbum:')).toList();

  for (final path in ['search3', 'getAlbum']) {
    test('lists land through $path, reorder and clear', () async {
      void serve(List<Song> answer) {
        if (path == 'search3') api.bulkSongPages[0] = answer;
        for (final song in answer) {
          api.albumDetails[song.albumId!] = Album(
            id: song.albumId!,
            name: 'Album',
            songs: [song],
          );
        }
      }

      serve(songs());
      await repair();
      expect(await stored('song-1'), [_one, _guest]);

      serve(songs(const [_guest, _one]));
      await repair();
      expect(await stored('song-1'), [_guest, _one]);

      serve(songs(null));
      await repair();
      expect(await stored('song-1'), isNull);
    }, skip: !sqliteAvailable);
  }

  test('an artist-only change keeps cover art revisions', () async {
    api.bulkSongPages[0] = songs(null);
    await repair();
    final before = await database.select(database.songsTable).get();

    api.bulkSongPages[0] = songs();
    await repair();

    final after = await database.select(database.songsTable).get();
    expect(after.map((s) => s.artists?.length), everyElement(2));
    expect(
      after.map((s) => s.coverArtRevision),
      before.map((s) => s.coverArtRevision),
    );
  }, skip: !sqliteAvailable);

  // Some servers leave songs out of the bulk index. The model-version resync is
  // a full repair, which asks for those albums instead of reusing them.
  test('a full repair fills an album the index leaves out', () async {
    api.bulkSongPages[0] = songs(null);
    await repair();
    api.bulkSongPages[0] = songs().sublist(0, 8);
    api.albumDetails['album-9'] = Album(
      id: 'album-9',
      name: 'Album',
      songs: [songs().last],
    );
    api.calls.clear();
    await repair();
    expect(detailCalls(), ['getAlbum:album-9']);
    expect(await stored('song-9'), [_one, _guest]);
  }, skip: !sqliteAvailable);

  test('a search result writes the list and never clears it', () async {
    await persistProvisionalSearchSongs(database.libraryDao, songs());
    expect(await stored('song-1'), [_one, _guest]);

    await persistProvisionalSearchSongs(database.libraryDao, songs(null));
    expect(await stored('song-1'), [_one, _guest]);
  }, skip: !sqliteAvailable);
}
