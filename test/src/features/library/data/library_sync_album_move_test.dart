import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';

import '../../../../helpers/test_database.dart';

/// A liked album that is renamed and moved gets new ids for itself and every
/// song; the songs' recording ids say where it went (#1500).
void main() {
  group('album renamed and moved', () {
    late NavisDatabase database;
    late FakeLibrarySyncApi api;
    late DriftLibrarySyncEngine engine;
    final likedAt = DateTime.utc(2026, 9, 5);

    setUp(() async {
      database = NavisDatabase(
        NativeDatabase.memory(setup: registerSearchFoldFunction),
      );
      final repository = ServerConfigRepository(
        database,
        credentials: FakeSyncCredentialStore(),
      );
      api = FakeLibrarySyncApi();
      engine = serialDriftEngine(
        api: api,
        database: database,
        repository: repository,
      );
      await repository.save(
        const ServerConfigModel(
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );
    });

    tearDown(() => database.close());

    Album album(
      String id,
      String name, {
      int songs = 3,
      String? recording,
      String artistId = 'artist',
      String artist = 'Artist',
      String? mbid,
      int? year,
      String? songIds,
    }) => Album(
      id: id,
      name: name,
      artistId: artistId,
      artist: artist,
      musicBrainzId: mbid,
      year: year,
      songCount: songs,
      songs: [
        for (var i = 0; i < songs; i++)
          Song(
            id: '${songIds ?? id}-$i',
            title: 'Track $i',
            albumId: id,
            artistId: artistId,
            musicBrainzId: '${recording ?? id}-rec-$i',
          ),
      ],
    );

    void serve(List<Album> albums) {
      api.artists
        ..clear()
        ..addAll([
          for (final id in {for (final album in albums) album.artistId!})
            Artist(id: id, name: 'Artist'),
          for (var i = 0; i < 10; i++) Artist(id: 'a$i', name: 'Other $i'),
        ]);
      api.fastPathPages[0] = albums;
      api.albumDetails
        ..clear()
        ..addAll({for (final album in albums) album.id: album});
      api.bulkSongPages[0] = [for (final album in albums) ...album.songs];
    }

    final fillers = [for (var i = 0; i < 30; i++) album('f$i', 'Filler $i')];
    final original = album('old', 'Original', recording: 'x', mbid: 'rel');

    Future<LibrarySyncState> run([HeldDeletionConfirmation? confirms]) =>
        engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair, confirms: confirms),
        );

    Future<AlbumsTableData?> stored(String id) =>
        database.libraryDao.getAlbumById(id);

    Future<List<LibraryRecoveryReviewTableData>> reviews() async => [
      for (final row
          in await database.select(database.libraryRecoveryReviewTable).get())
        if (row.disposition == 'pending') row,
    ];

    Future<void> expectSuggested(List<String> ids) async {
      final entry = (await reviews()).singleWhere((r) => r.oldId == 'old');
      for (final id in ids) {
        expect(entry.candidateJson, contains('"$id"'));
        expect((await stored(id))!.starred, isNull);
      }
      expect((await stored('old'))!.starred, isNotNull);
    }

    final renamed = album('new', 'Renamed', recording: 'x', mbid: 'rel');
    final untagged = album('old', 'Original', recording: 'x');
    final untaggedRenamed = album('new', 'Renamed', recording: 'x');

    /// [before] is committed, `old` in it liked and rated, then the server
    /// serves [after] and one full check runs.
    Future<void> move(
      List<Album> before,
      List<Album> after, {
      bool liked = true,
      Future<void> Function()? then,
    }) async {
      serve([...before, ...fillers]);
      expect((await run()).candidateStatus, isNull);
      await (database.update(
        database.albumsTable,
      )..where((t) => t.id.equals('old'))).write(
        AlbumsTableCompanion(
          starred: Value(liked ? likedAt : null),
          userRating: const Value(4),
        ),
      );
      await then?.call();
      serve([...after, ...fillers]);
      expect((await run()).candidateStatus, isNull);
    }

    Future<List<String>> queued() async => [
      for (final action in await database.starSyncDao.getPendingActions())
        '${action.itemId}:${action.operation}:${action.action}',
    ]..sort();

    test('an album the user never chose leaves no entry', () async {
      serve([original, ...fillers]);
      await run();
      serve([renamed, ...fillers]);

      await run();
      expect(await stored('old'), isNull);
      expect((await stored('new'))!.starred, isNull);
      expect(await reviews(), isEmpty);
    }, skip: !sqliteAvailable);

    for (final tagged in [true, false]) {
      test(
        'one already added by an incremental check, tagged $tagged',
        () async {
          final added = tagged ? renamed : untaggedRenamed;
          serve([tagged ? original : untagged, ...fillers]);
          await run();
          await (database.update(
            database.albumsTable,
          )..where((t) => t.id.equals('old'))).write(
            AlbumsTableCompanion(
              starred: Value(likedAt),
              userRating: const Value(4),
            ),
          );
          serve([tagged ? original : untagged, added, ...fillers]);
          api.newestPages[0] = [added];
          await engine.executeSyncPlan(
            syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
          );
          expect(await stored('new'), isNotNull);
          serve([added, ...fillers]);
          api.newestPages.clear();

          await run();
          await expectSuggested(['new']);
          expect(await queued(), isEmpty);
        },
        skip: !sqliteAvailable,
      );
    }

    test('two editions that both hold it are only suggested', () async {
      await move(
        [untagged],
        [untaggedRenamed, album('new2', 'Renamed Too', recording: 'x')],
      );
      await expectSuggested(['new', 'new2']);

      // The old songs are gone by now; the suggestion stays.
      await run();
      await expectSuggested(['new', 'new2']);
    }, skip: !sqliteAvailable);

    for (final (label, before, after) in [
      (
        'a release id on the old side only',
        original,
        album('new', 'Remaster', recording: 'x'),
      ),
      (
        'a release id on the new side only',
        untagged,
        album('new', 'Remaster', recording: 'x', mbid: 'rel'),
      ),
      (
        'the same songs from another year',
        album('old', 'Original', recording: 'x', year: 2001),
        album('new', 'Renamed', recording: 'x', year: 2011),
      ),
      (
        'a compilation of the same size',
        untagged,
        album('new', 'Summer Hits', recording: 'x', artist: 'Various Artists'),
      ),
    ]) {
      test('$label is only suggested', () async {
        await move([before], [after]);

        await expectSuggested(['new']);
        expect(await queued(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    test('a compilation of another size is nothing', () async {
      await move(
        [original],
        [album('new', 'Summer Hits', songs: 5, recording: 'x')],
      );

      final entry = (await reviews()).singleWhere((r) => r.oldId == 'old');
      expect(entry.candidateJson ?? '', isNot(contains('"new"')));
      expect((await stored('new'))!.starred, isNull);
      expect(await queued(), isEmpty);
    }, skip: !sqliteAvailable);

    // A twin that left unliked, however little is stored about it.
    for (final (label, songIds, forget) in [
      ('without recording ids', null, 'UPDATE songs SET recording_mbid = NULL'),
      (
        'without recording ids, its song ids kept',
        'twin',
        'UPDATE songs SET recording_mbid = NULL',
      ),
      ('without stored songs', null, 'DELETE FROM songs'),
      ('one song short', null, "DELETE FROM songs WHERE id = 'twin-0'"),
    ]) {
      test('a twin $label is only suggested', () async {
        await move(
          [untagged, album('twin', 'Original (Remaster)', recording: 'x')],
          [album('new', 'Remaster', recording: 'x', songIds: songIds)],
          then: () => database.customStatement(
            forget.contains(' id = ')
                ? forget
                : "$forget WHERE album_id = 'twin'",
          ),
        );

        await expectSuggested(['new']);
        expect(await queued(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    // Its own songs moved to an album that lost the recording ids.
    for (final size in [3, 9]) {
      test('another holder of $size own songs takes nothing', () async {
        final own = album('new2', 'Renamed', songs: size, songIds: 'old');
        await move(
          [untagged],
          [
            own.copyWith(
              songs: [
                for (final song in own.songs)
                  song.copyWith(musicBrainzId: null),
              ],
            ),
            album('new', 'Copy', recording: 'x'),
          ],
        );

        await expectSuggested(['new']);
        expect((await stored('new2'))!.starred, isNull);
        expect(await queued(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    test('songs without recording ids are no evidence', () async {
      Album bare(Album full) => full.copyWith(
        songs: [
          for (final song in full.songs) song.copyWith(musicBrainzId: null),
        ],
      );
      await move([bare(untagged)], [bare(untaggedRenamed)]);

      final entry = (await reviews()).singleWhere((r) => r.oldId == 'old');
      expect(entry.candidateJson ?? '', isNot(contains('"new"')));
      expect((await stored('old'))!.starred, isNotNull);
      expect((await stored('new'))!.starred, isNull);
      expect(await queued(), isEmpty);
    }, skip: !sqliteAvailable);

    test('applying the suggestion moves like and rating once', () async {
      await move([untagged], [untaggedRenamed]);
      await expectSuggested(['new']);
      expect(await queued(), isEmpty);

      // What Unavailable Items does on Relink.
      await database.songIdentityDao.remapAlbumIdentity(
        oldAlbumId: 'old',
        canonicalAlbumId: 'new',
        matchReason: 'manualReview',
      );
      await run();

      final moved = (await stored('new'))!;
      expect(moved.starred, isNotNull);
      expect(moved.userRating, 4);
      expect(await stored('old'), isNull);
      expect(await queued(), ['new:rating:4', 'new:star:star']);
    }, skip: !sqliteAvailable);

    test('a suggestion also follows the approval of a held removal', () async {
      serve([untagged, fillers.first]);
      expect((await run()).candidateStatus, isNull);
      await (database.update(database.albumsTable)
            ..where((t) => t.id.equals('old')))
          .write(AlbumsTableCompanion(starred: Value(likedAt)));
      serve([untaggedRenamed, fillers.first]);
      expect((await run()).candidateStatus, 'awaitingDeletionConfirmation');
      final held = await database.librarySyncDao.getOrCreateState(1);

      final state = await run(
        HeldDeletionConfirmation(
          serverId: 1,
          generation: held.candidateGeneration!,
          count: held.deletionCandidateCount,
          fingerprint: held.deletionCandidateFingerprint!,
        ),
      );

      expect(state.candidateStatus, isNull);
      await expectSuggested(['new']);
      expect(await queued(), isEmpty);
    }, skip: !sqliteAvailable);

    // The release id an old row had may be a wrong tag another album shares.
    final first = album('twin', 'Album', recording: 'x', mbid: 'rel');
    for (final (label, recording, mbid, songIds) in [
      ('corrected', 'x', 'relB', null),
      ('corrected, song ids kept', 'x', 'relB', 'old'),
      ('dropped, song ids kept', 'x', null, 'old'),
      ('corrected with the recording ids, song ids kept', 'z', 'relB', 'old'),
    ]) {
      test('a wrong release id $label carries nothing', () async {
        await move(
          [album('old', 'Reissue', recording: 'x', mbid: 'rel'), first],
          [
            first,
            album(
              'new',
              'Reissue',
              recording: recording,
              mbid: mbid,
              songIds: songIds,
            ),
          ],
        );

        await expectSuggested(['twin']);
        expect(await queued(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    final second = album('old2', 'Second Copy', recording: 'x', mbid: 'rel');
    Future<void> moveBoth(Album target, {DateTime? secondLike}) => move(
      [original, second],
      [target],
      then: () =>
          (database.update(
            database.albumsTable,
          )..where((t) => t.id.equals('old2'))).write(
            AlbumsTableCompanion(
              starred: Value(secondLike),
              userRating: const Value(2),
            ),
          ),
    );

    test('two old albums of one release, one new name, lose nothing', () async {
      await moveBoth(renamed, secondLike: likedAt);

      await expectSuggested(['new']);
      expect((await stored('old2'))!.userRating, 2);
      expect((await stored('new'))!.userRating, isNull);
      expect(await queued(), isEmpty);
    }, skip: !sqliteAvailable);

    test('the album that kept its name wins, the other stays', () async {
      await moveBoth(album('new', 'Second Copy', recording: 'x', mbid: 'rel'));

      expect((await stored('new'))!.userRating, 2);
      expect((await stored('old'))!.userRating, 4);
      expect((await reviews()).map((r) => r.oldId), ['old']);
      expect(await queued(), ['new:rating:2']);
    }, skip: !sqliteAvailable);
  });
}
