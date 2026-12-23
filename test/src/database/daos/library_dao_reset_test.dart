import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

/// #1485: a library reset keeps what waits in Unavailable Items.
void main() {
  late NavisDatabase database;
  final liked = DateTime.utc(2026, 9, 5);

  setUp(() async {
    database = createTestDatabase();
    await database.customStatement(
      'INSERT INTO server_config (id, url, username, api_version) '
      "VALUES (1, 'https://example.com', 'alice', '1.16.1')",
    );
  });
  tearDown(() => database.close());

  Future<void> review(
    String type,
    String id, [
    String disposition = 'pending',
  ]) => database.customStatement(
    'INSERT INTO library_recovery_review (server_id, entity_type, old_id, '
    'reason, disposition, created_at, updated_at) '
    "VALUES (1, ?, ?, 'missingFromCatalog', ?, 0, 0)",
    [type, id, disposition],
  );

  // As a promotion leaves them: held songs are retained without parents,
  // held albums and artists are bare provisional rows. The upserts write
  // canonical rows, so the state is set afterwards.
  Future<void> song(String id, {int? rating}) async {
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: id,
        title: id,
        starred: Value(rating == null ? liked : null),
        userRating: Value(rating),
      ),
    ]);
    await database.customStatement(
      'UPDATE songs SET server_deleted_at = 1, '
      "catalog_availability = 'confirmedMissing' WHERE id = ?",
      [id],
    );
  }

  Future<void> album(String id, {bool provisional = true, int? rating}) async {
    await database.libraryDao.upsertAlbums([
      AlbumsTableCompanion.insert(
        id: id,
        name: id,
        starred: Value(rating == null ? liked : null),
        userRating: Value(rating),
      ),
    ]);
    await database.customStatement(
      'UPDATE albums SET is_provisional = ? WHERE id = ?',
      [if (provisional) 1 else 0, id],
    );
  }

  Future<void> artist(String id) async {
    await database.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: id, name: id, starred: Value(liked)),
    ]);
    await database.customStatement(
      'UPDATE artists SET is_provisional = 1 WHERE id = ?',
      [id],
    );
  }

  for (final disposition in ['pending', 'keptForLater']) {
    test('a $disposition liked or rated song survives', () async {
      await song('liked');
      await song('rated', rating: 3);
      await review('song', 'liked', disposition);
      await review('song', 'rated', disposition);
      await database.libraryDao.clearLibraryData();
      expect(
        (await database.libraryDao.getSongById('liked'))?.starred,
        isNotNull,
      );
      expect((await database.libraryDao.getSongById('rated'))?.userRating, 3);
    });

    test('a $disposition liked or rated album survives', () async {
      await album('liked');
      await album('rated', rating: 4);
      await review('album', 'liked', disposition);
      await review('album', 'rated', disposition);
      await database.libraryDao.clearLibraryData();
      expect(
        (await database.libraryDao.getAlbumById('liked'))?.starred,
        isNotNull,
      );
      expect((await database.libraryDao.getAlbumById('rated'))?.userRating, 4);
    });

    test('a $disposition liked artist survives', () async {
      await artist('liked');
      await review('artist', 'liked', disposition);
      await database.libraryDao.clearLibraryData();
      expect(
        (await database.libraryDao.getArtistById('liked'))?.starred,
        isNotNull,
      );
    });
  }

  test('a hidden song a catalog write lists again is fully back', () async {
    await song('s');
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 's', title: 's'),
    ]);
    final row = (await database.libraryDao.getSongById('s'))!;
    expect(row.serverDeletedAt, isNull);
    expect(row.catalogAvailability, isNull);
  });

  test('a hidden external song kept by history stays provisional', () async {
    await song('ext-1');
    await database.customStatement(
      "UPDATE songs SET is_external = 1 WHERE id = 'ext-1'",
    );
    await database.customStatement(
      'INSERT INTO play_history (song_id, played_at) '
      "VALUES ('ext-1', 0)",
    );
    await database.libraryDao.clearLibraryData();
    final row = (await database.libraryDao.getSongById('ext-1'))!;
    expect(row.isProvisional, isTrue);
  });

  test('what has no open review is still deleted', () async {
    // Hidden but not chosen: a rating of 0 is how a server says unrated.
    await song('none', rating: 0);
    await song('closed', rating: 0);
    await review('song', 'closed', 'removedFromLiked');
    await album('none');
    await album('closed');
    await review('album', 'closed', 'relinked');
    // Kept for later and since returned: a live album is not held by it.
    await album('returned', provisional: false);
    await review('album', 'returned', 'keptForLater');
    await artist('none');
    await artist('closed');
    await review('artist', 'closed', 'removedFromLiked');
    await database.libraryDao.upsertProvisionalAlbums([
      AlbumsTableCompanion.insert(
        id: 'ext-album',
        name: 'ext',
        isExternal: const Value(true),
        starred: Value(liked),
      ),
    ]);

    await database.libraryDao.clearLibraryData();

    expect(await database.select(database.songsTable).get(), isEmpty);
    expect(await database.select(database.albumsTable).get(), isEmpty);
    expect(await database.select(database.artistsTable).get(), isEmpty);
  });

  test('a second reset in a row loses nothing', () async {
    await song('held');
    await album('held');
    await artist('held');
    for (final type in ['song', 'album', 'artist']) {
      await review(type, 'held');
    }
    await database.libraryDao.clearLibraryData();
    await database.libraryDao.clearLibraryData();
    expect(await database.libraryDao.getSongById('held'), isNotNull);
    expect(await database.libraryDao.getAlbumById('held'), isNotNull);
    expect(await database.libraryDao.getArtistById('held'), isNotNull);
    expect(await pendingRecoveryReviews(database, 1), hasLength(3));
  });

  test('the clean-up after a reset keeps a held rated song', () async {
    await song('held', rating: 3);
    await review('song', 'held');
    await database.libraryDao.clearLibraryData();
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect((await database.libraryDao.getSongById('held'))?.userRating, 3);
  });

  test('the clean-up after a reset keeps a kept-for-later song with nothing '
      'chosen', () async {
    await song('held', rating: 0);
    await review('song', 'held', 'keptForLater');
    await database.libraryDao.clearLibraryData();
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect(await database.libraryDao.getSongById('held'), isNotNull);
  });

  test('a song with nothing chosen on a held album is still deleted', () async {
    await album('held');
    await review('album', 'held');
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: 'plain',
        title: 'plain',
        albumId: const Value('held'),
      ),
    ]);
    await database.libraryDao.clearLibraryData();
    expect(await database.libraryDao.getSongById('plain'), isNull);
    expect(await database.libraryDao.getAlbumById('held'), isNotNull);
  });

  // A rated provisional song of [artistId], with no review of its own.
  Future<void> ratedSong(String id, {String? artistId}) async {
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: id,
        title: id,
        artistId: Value(artistId),
        userRating: const Value(3),
      ),
    ]);
    await database.customStatement(
      'UPDATE songs SET is_provisional = 1 WHERE id = ?',
      [id],
    );
  }

  test('the clean-up keeps a rated song of a held artist', () async {
    await artist('held');
    await review('artist', 'held');
    await ratedSong('mine', artistId: 'held');
    await database.libraryDao.clearLibraryData();
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect(await database.libraryDao.getSongById('mine'), isNotNull);
  });

  test('the clean-up collects a rated song without parents beside open '
      'reviews', () async {
    await album('held');
    await review('album', 'held');
    await artist('held');
    await review('artist', 'held');
    await ratedSong('loose');
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect(await database.libraryDao.getSongById('loose'), isNull);
  });

  test('a song kept by the reset counts as live until the rebuild', () async {
    await song('held');
    await review('song', 'held');
    await database.libraryDao.clearLibraryData();
    // Held rows are nothing a snapshot could lose.
    expect(await database.libraryDao.hasLiveCatalogRows(), isFalse);
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'played', title: 'played'),
    ]);
    await review('song', 'played');
    await database.libraryDao.clearLibraryData();
    expect(await database.libraryDao.hasLiveCatalogRows(), isTrue);
  });

  test('a reset marks only the open album reviews', () async {
    await review('album', 'open');
    await review('album', 'kept', 'keptForLater');
    await review('album', 'closed', 'relinked');
    await review('artist', 'open');
    await review('song', 'open');
    await database.libraryDao.clearLibraryData();
    expect(
      {
        for (final row
            in await database.select(database.libraryRecoveryReviewTable).get())
          if (row.evidenceGeneration == -1) '${row.entityType} ${row.oldId}',
      },
      {'album open', 'album kept'},
    );
  });
}
