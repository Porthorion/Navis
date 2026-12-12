import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';

import '../../../helpers/test_database.dart';

void main() {
  late NavisDatabase db;
  setUp(() => db = NavisDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  MediaItem item(String id) => MediaItem(id: id, title: 'T');

  Future<void> seed({
    String? albumArtist = 'Album Artist',
    int? year = 1999,
    int? track = 4,
    int? disc = 2,
    List<String>? genres = const ['Rock', 'Pop'],
    bool album = true,
  }) async {
    if (album) {
      await db.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'al',
          name: 'Album',
          artistName: Value(albumArtist),
          year: Value(year),
        ),
      ]);
    }
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: 's1',
        title: 'Song',
        albumId: album ? const Value('al') : const Value.absent(),
        track: Value(track),
        discNumber: Value(disc),
        genres: Value(genres),
      ),
    ]);
  }

  test('song and album fields, first genre only', () async {
    await seed();
    expect(await libraryTrackMeta(db.libraryDao, item('s1')), (
      albumArtist: 'Album Artist',
      track: 4,
      disc: 2,
      year: 1999,
      genre: 'Rock',
    ));
  }, skip: !sqliteAvailable);

  test('zero or negative numbers and an empty artist become null', () async {
    await seed(albumArtist: '', year: 0, track: 0, disc: -1, genres: []);
    expect(await libraryTrackMeta(db.libraryDao, item('s1')), (
      albumArtist: null,
      track: null,
      disc: null,
      year: null,
      genre: null,
    ));
  }, skip: !sqliteAvailable);

  test(
    'a blank first genre is trimmed to null, a padded one is trimmed',
    () async {
      await seed(genres: ['  ', 'Rock']);
      expect(
        (await libraryTrackMeta(db.libraryDao, item('s1')))?.genre,
        isNull,
      );
      await db.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 's2',
          title: 'Song',
          genres: const Value([' Jazz ']),
        ),
      ]);
      expect(
        (await libraryTrackMeta(db.libraryDao, item('s2')))?.genre,
        'Jazz',
      );
    },
    skip: !sqliteAvailable,
  );

  test('a song without an album row still gives track and disc', () async {
    await seed(album: false);
    final meta = await libraryTrackMeta(db.libraryDao, item('s1'));
    expect(meta?.track, 4);
    expect(meta?.disc, 2);
    expect(meta?.albumArtist, isNull);
    expect(meta?.year, isNull);
  }, skip: !sqliteAvailable);

  test('a song the library does not know gives null', () async {
    expect(await libraryTrackMeta(db.libraryDao, item('gone')), isNull);
  }, skip: !sqliteAvailable);
}
