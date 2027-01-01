import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  group('StarSyncDao', () {
    late NavisDatabase database;

    setUp(() {
      database = NavisDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await database.close();
    });

    test('releaseConnectionFailures frees only connection waits', () async {
      final dao = database.starSyncDao;
      final retryAt = DateTime.utc(2030);
      const types = [
        'connection',
        // What builds before 2.0.0 stored.
        'SubsonicConnectionException',
        'authentication',
        'SubsonicGenericException',
      ];
      for (final type in types) {
        await dao.queueStarAction(
          itemId: type,
          itemType: 'song',
          action: 'star',
        );
        await dao.recordFailure(
          (await dao.getPendingActions()).last,
          errorType: type,
          retryAt: retryAt,
        );
      }

      await dao.releaseConnectionFailures();

      final rows = await dao.getPendingActions();
      expect(rows.map((row) => row.notBefore == null), [
        true,
        true,
        false,
        false,
      ]);
      expect(rows.map((row) => row.attemptCount), everyElement(1));
    });

    test(
      'queueStarAction keeps only the latest pending action per item',
      () async {
        await database.starSyncDao.queueStarAction(
          itemId: 'song-1',
          itemType: 'song',
          action: 'star',
        );
        await database.starSyncDao.queueStarAction(
          itemId: 'song-1',
          itemType: 'song',
          action: 'unstar',
        );

        final pending = await database.starSyncDao.getPendingActions();

        expect(pending, hasLength(1));
        expect(pending.single.itemId, 'song-1');
        expect(pending.single.itemType, 'song');
        expect(pending.single.action, 'unstar');
      },
      skip: !sqliteAvailable,
    );

    test('removeAction journals star and rating deliveries; an unknown id journals nothing', () async {
      final dao = database.starSyncDao;
      await dao.setStarred(itemId: 'a1', itemType: 'album', liked: true);
      await dao.setRating(itemId: 'a1', itemType: 'album', rating: 3);
      final epoch = DateTime.fromMillisecondsSinceEpoch(0);
      await database.customStatement(
        'DELETE FROM library_sync_local_mutations',
      );
      final pending = await dao.getPendingActions();
      expect(pending, hasLength(2));

      for (final action in pending) {
        await dao.removeAction(action.id);
      }

      expect(await dao.getPendingActions(), isEmpty);
      final journal = await database.librarySyncDao.getLocalStarMutationsSince(
        epoch,
      );
      expect(journal['album'], <String>{'a1'});
      final ratings = await database.librarySyncDao.getLocalMutationsSince(
        epoch,
        operation: 'rating',
      );
      expect(ratings['album'], <String>{'a1'});

      // Unknown id: nothing removed, nothing journaled.
      await database.customStatement(
        'DELETE FROM library_sync_local_mutations',
      );
      expect(await dao.removeAction(9999), 0);
      expect(
        (await database.librarySyncDao.getLocalStarMutationsSince(epoch)).values
            .expand((ids) => ids),
        isEmpty,
      );
    }, skip: !sqliteAvailable);

    group(
      'provisional rows keep an annotation delivered during a snapshot',
      () {
        final liked = DateTime.utc(2026);

        test('unliked song', () async {
          final lib = database.libraryDao;
          await lib.upsertProvisionalSongs([
            SongsTableCompanion.insert(
              id: 's1',
              title: 'S',
              starred: Value(liked),
            ),
          ]);
          await database.starSyncDao.setStarred(
            itemId: 's1',
            itemType: 'song',
            liked: false,
          );
          final runStart = DateTime.now().subtract(const Duration(seconds: 5));
          for (final a in await database.starSyncDao.getPendingActions()) {
            await database.starSyncDao.removeAction(a.id);
          }
          await lib.upsertProvisionalSongs(
            [
              SongsTableCompanion.insert(
                id: 's1',
                title: 'S',
                starred: Value(liked),
              ),
            ],
            snapshotStartedAt: runStart,
            preserveKnownMetadata: true,
          );
          expect((await lib.getSongById('s1'))?.starred, isNull);
        }, skip: !sqliteAvailable);

        test('unliked artist', () async {
          final lib = database.libraryDao;
          await lib.upsertProvisionalArtists([
            ArtistsTableCompanion.insert(
              id: 'ar1',
              name: 'A',
              starred: Value(liked),
            ),
          ]);
          await database.starSyncDao.setStarred(
            itemId: 'ar1',
            itemType: 'artist',
            liked: false,
          );
          final runStart = DateTime.now().subtract(const Duration(seconds: 5));
          for (final a in await database.starSyncDao.getPendingActions()) {
            await database.starSyncDao.removeAction(a.id);
          }
          await lib.upsertProvisionalArtists(
            [
              ArtistsTableCompanion.insert(
                id: 'ar1',
                name: 'A',
                starred: Value(liked),
              ),
            ],
            snapshotStartedAt: runStart,
            preserveKnownMetadata: true,
          );
          expect((await lib.getArtistById('ar1'))?.starred, isNull);
        }, skip: !sqliteAvailable);

        test('rated album', () async {
          final lib = database.libraryDao;
          await lib.upsertProvisionalAlbums([
            AlbumsTableCompanion.insert(id: 'al1', name: 'A'),
          ]);
          await database.starSyncDao.setRating(
            itemId: 'al1',
            itemType: 'album',
            rating: 4,
          );
          final runStart = DateTime.now().subtract(const Duration(seconds: 5));
          for (final a in await database.starSyncDao.getPendingActions()) {
            await database.starSyncDao.removeAction(a.id);
          }
          await lib.upsertProvisionalAlbums(
            [
              AlbumsTableCompanion.insert(
                id: 'al1',
                name: 'A',
                userRating: const Value(2),
              ),
            ],
            snapshotStartedAt: runStart,
            preserveKnownMetadata: true,
          );
          expect((await lib.getAlbumById('al1'))?.userRating, 4);
        }, skip: !sqliteAvailable);
      },
    );

    group('remote copies (ext- ids)', () {
      Future<void> seed() async {
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'lib-1', title: 'So it goes'),
          SongsTableCompanion.insert(
            id: 'ext-deezer-song-9',
            title: 'So It Goes',
          ),
        ]);
      }

      test('a remote copy is refused: no star, no queue', () async {
        await seed();

        final liked = await database.starSyncDao.toggleSongStarred(
          'ext-deezer-song-9',
        );

        expect(liked, isNull);
        expect(
          await database.libraryDao.getSongStarred('ext-deezer-song-9'),
          isNull,
        );
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
      }, skip: !sqliteAvailable);

      test('a relinked remote copy is still not redirected', () async {
        await seed();
        await database.songIdentityDao.remapSongIdentity(
          oldSongId: 'ext-deezer-song-9',
          canonicalSongId: 'lib-1',
          matchReason: 'metadata',
        );

        expect(
          await database.starSyncDao.toggleSongStarred('ext-deezer-song-9'),
          isNull,
        );
        expect(await database.libraryDao.getSongStarred('lib-1'), isNull);
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
      }, skip: !sqliteAvailable);

      Future<void> seedFlagged() =>
          database.libraryDao.upsertSongs(<SongsTableCompanion>[
            SongsTableCompanion.insert(
              id: 'pl-deezer-1',
              title: 'Flagged',
              isExternal: const Value(true),
            ),
          ]);

      test('a song flagged external with a plain id is refused', () async {
        await seedFlagged();

        expect(
          await database.starSyncDao.toggleSongStarred('pl-deezer-1'),
          isNull,
        );
        expect(await database.libraryDao.getSongStarred('pl-deezer-1'), isNull);
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
      }, skip: !sqliteAvailable);

      test('dropRemoteSongLikes also clears external-flagged rows', () async {
        await seed();
        await seedFlagged();
        await database.libraryDao.setEntityStarred(
          'song',
          'pl-deezer-1',
          DateTime(2026),
        );
        await database.starSyncDao.queueStarAction(
          itemId: 'pl-deezer-1',
          itemType: 'song',
          action: 'star',
        );

        expect(await database.starSyncDao.dropRemoteSongLikes(), 1);

        expect(await database.libraryDao.getSongStarred('pl-deezer-1'), isNull);
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
      }, skip: !sqliteAvailable);

      test('a library song toggles as before', () async {
        await seed();

        expect(await database.starSyncDao.toggleSongStarred('lib-1'), isTrue);
        expect(await database.starSyncDao.toggleSongStarred('lib-1'), isFalse);
      }, skip: !sqliteAvailable);

      test(
        'dropRemoteSongLikes clears remote likes locally, nothing queued',
        () async {
          await seed();
          await database.libraryDao.setEntityStarred(
            'song',
            'ext-deezer-song-9',
            DateTime(2026),
          );
          await database.libraryDao.setEntityStarred(
            'song',
            'lib-1',
            DateTime(2026),
          );
          await database.starSyncDao.queueStarAction(
            itemId: 'ext-deezer-song-9',
            itemType: 'song',
            action: 'star',
          );

          expect(await database.starSyncDao.dropRemoteSongLikes(), 1);

          expect(
            await database.libraryDao.getSongStarred('ext-deezer-song-9'),
            isNull,
          );
          expect(await database.libraryDao.getSongStarred('lib-1'), isNotNull);
          expect(await database.starSyncDao.getPendingActions(), isEmpty);
        },
        skip: !sqliteAvailable,
      );

      Future<void> remap() => database.songIdentityDao.remapSongIdentity(
        oldSongId: 'ext-deezer-song-9',
        canonicalSongId: 'lib-1',
        matchReason: 'metadata',
      );

      Future<void> likeExt({required bool sent}) async {
        await database.libraryDao.setEntityStarred(
          'song',
          'ext-deezer-song-9',
          DateTime(2026),
        );
        if (!sent) {
          await database.starSyncDao.queueStarAction(
            itemId: 'ext-deezer-song-9',
            itemType: 'song',
            action: 'star',
          );
        }
      }

      test(
        'an unsent remote like moves to the library song on relink',
        () async {
          await seed();
          await likeExt(sent: false);

          await remap();

          expect(await database.libraryDao.getSongStarred('lib-1'), isNotNull);
          final pending = await database.starSyncDao.getPendingActions();
          expect(pending.map((p) => (p.itemId, p.action)), [('lib-1', 'star')]);
        },
        skip: !sqliteAvailable,
      );

      test(
        'a sent remote like carries nothing onto the library song',
        () async {
          await seed();
          await likeExt(sent: true);

          await remap();

          expect(await database.libraryDao.getSongStarred('lib-1'), isNull);
          expect(await database.starSyncDao.getPendingActions(), isEmpty);
        },
        skip: !sqliteAvailable,
      );

      test('a pending unlike of the library song survives a relink', () async {
        await seed();
        await database.starSyncDao.setStarred(
          itemId: 'lib-1',
          itemType: 'song',
          liked: false,
        );
        await likeExt(sent: true);

        await remap();

        expect(await database.libraryDao.getSongStarred('lib-1'), isNull);
        final pending = await database.starSyncDao.getPendingActions();
        expect(pending.map((p) => (p.itemId, p.action)), [('lib-1', 'unstar')]);
      }, skip: !sqliteAvailable);

      test('an unsent remote like does not replace a pending unlike', () async {
        await seed();
        await database.starSyncDao.setStarred(
          itemId: 'lib-1',
          itemType: 'song',
          liked: false,
        );
        await likeExt(sent: false);

        await remap();

        expect(await database.libraryDao.getSongStarred('lib-1'), isNull);
        final pending = await database.starSyncDao.getPendingActions();
        expect(pending.map((p) => (p.itemId, p.action)), [('lib-1', 'unstar')]);
      }, skip: !sqliteAvailable);
    });

    test('clearSongLikesLocally unlikes without queueing and drops pending star rows', () async {
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'gone', title: 'Gone'),
        SongsTableCompanion.insert(id: 'other', title: 'Other'),
      ]);
      await database.starSyncDao.setStarred(
        itemId: 'gone',
        itemType: 'song',
        liked: true,
      );
      await database.starSyncDao.setStarred(
        itemId: 'other',
        itemType: 'song',
        liked: true,
      );
      await database.starSyncDao.setRating(
        itemId: 'gone',
        itemType: 'song',
        rating: 4,
      );

      await database.starSyncDao.clearSongLikesLocally(['gone']);

      expect(await database.libraryDao.getSongStarred('gone'), isNull);
      expect(await database.libraryDao.getSongStarred('other'), isNotNull);
      final pending = await database.starSyncDao.getPendingActions();
      expect(pending.map((p) => '${p.itemId}:${p.operation}'), [
        'other:star',
        'gone:rating',
      ]);
    }, skip: !sqliteAvailable);
  });

  test('a carried row id is never reused by a later one', () async {
    final database = NavisDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final dao = database.starSyncDao;
    Future<void> carry(String id) => dao.queueAction(
      itemId: id,
      itemType: 'song',
      operation: 'star',
      action: 'star',
      carried: true,
    );

    await carry('a');
    final first = (await dao.getPendingActions()).single.id;
    await dao.queueStarAction(itemId: 'a', itemType: 'song', action: 'star');
    await carry('b');
    // A late acknowledgement of the replaced row.
    await dao.removeAction(first);

    final left = await dao.getPendingActions();
    expect(left.map((row) => row.itemId), unorderedEquals(['a', 'b']));
    expect(left.firstWhere((row) => row.itemId == 'b').id, isNot(first));
  });
}
