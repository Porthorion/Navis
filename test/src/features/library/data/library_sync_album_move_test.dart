import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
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
    }) => Album(
      id: id,
      name: name,
      artistId: artistId,
      artist: 'Artist',
      songCount: songs,
      songs: [
        for (var i = 0; i < songs; i++)
          Song(
            id: '$id-$i',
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

    final fillers = [for (var i = 0; i < 10; i++) album('f$i', 'Filler $i')];
    final original = album('old', 'Original', recording: 'x');

    Future<LibrarySyncState> run([HeldDeletionConfirmation? confirms]) =>
        engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair, confirms: confirms),
        );

    /// A committed catalog whose album `old` the user liked and rated.
    Future<void> likeOriginal([List<Album>? others]) async {
      serve([original, ...others ?? fillers]);
      expect((await run()).candidateStatus, isNull);
      await (database.update(
        database.albumsTable,
      )..where((t) => t.id.equals('old'))).write(
        AlbumsTableCompanion(
          starred: Value(likedAt),
          userRating: const Value(4),
        ),
      );
    }

    Future<AlbumsTableData?> stored(String id) =>
        database.libraryDao.getAlbumById(id);

    Future<List<LibraryRecoveryReviewTableData>> reviews() async => [
      for (final row
          in await database.select(database.libraryRecoveryReviewTable).get())
        if (row.disposition == 'pending') row,
    ];

    Future<void> expectCarried() async {
      final moved = (await stored('new'))!;
      expect(moved.starred, isNotNull);
      expect(moved.userRating, 4);
      expect(await stored('old'), isNull);
      expect(await reviews(), isEmpty);
    }

    Future<void> expectSuggested(List<String> ids) async {
      final entry = (await reviews()).singleWhere((r) => r.oldId == 'old');
      for (final id in ids) {
        expect(entry.candidateJson, contains('"$id"'));
        expect((await stored(id))!.starred, isNull);
      }
      expect((await stored('old'))!.starred, isNotNull);
    }

    final renamed = album('new', 'Renamed', recording: 'x');

    test('the like and rating follow it', () async {
      await likeOriginal();
      serve([renamed, ...fillers]);

      expect((await run()).candidateStatus, isNull);
      await expectCarried();
    }, skip: !sqliteAvailable);

    test('they follow it to a new artist id too', () async {
      await likeOriginal();
      serve([
        album('new', 'Renamed', recording: 'x', artistId: 'artist2'),
        ...fillers.map((a) => album(a.id, a.name, artistId: 'artist2')),
      ]);

      expect((await run()).candidateStatus, isNull);
      await expectCarried();
      expect((await stored('new'))!.artistId, 'artist2');
    }, skip: !sqliteAvailable);

    test('an album the user never chose leaves no entry', () async {
      serve([original, ...fillers]);
      await run();
      serve([renamed, ...fillers]);

      await run();
      expect(await stored('old'), isNull);
      expect((await stored('new'))!.starred, isNull);
      expect(await reviews(), isEmpty);
    }, skip: !sqliteAvailable);

    test('they follow at the approval of a held removal', () async {
      await likeOriginal(fillers.sublist(0, 1));
      serve([renamed, fillers.first]);
      expect((await run()).candidateStatus, 'awaitingDeletionConfirmation');
      expect((await stored('old'))!.starred, isNotNull);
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
      await expectCarried();
    }, skip: !sqliteAvailable);

    test(
      'one already added by an incremental check is only suggested',
      () async {
        await likeOriginal();
        serve([original, renamed, ...fillers]);
        api.newestPages[0] = [renamed];
        await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        expect(await stored('new'), isNotNull);
        serve([renamed, ...fillers]);
        api.newestPages.clear();

        await run();
        await expectSuggested(['new']);
      },
      skip: !sqliteAvailable,
    );

    test('two editions that both hold it are only suggested', () async {
      await likeOriginal();
      serve([
        renamed,
        album('new2', 'Renamed Too', recording: 'x'),
        ...fillers,
      ]);

      await run();
      await expectSuggested(['new', 'new2']);

      // The old songs are gone by now; the suggestion stays.
      await run();
      await expectSuggested(['new', 'new2']);
    }, skip: !sqliteAvailable);

    test('a liked song on it does not stop the carry', () async {
      await likeOriginal();
      await (database.update(database.songsTable)
            ..where((t) => t.id.equals('old-0')))
          .write(SongsTableCompanion(starred: Value(likedAt)));
      serve([renamed, ...fillers]);

      await run();
      await expectCarried();
    }, skip: !sqliteAvailable);

    test('a downloaded song does not stop the carry either', () async {
      await likeOriginal();
      await database
          .into(database.cachedTracksTable)
          .insert(
            CachedTracksTableCompanion.insert(
              songId: 'old-0',
              filePath: '/nowhere/old-0.flac',
              fileSize: 1,
              format: 'flac',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: likedAt,
            ),
          );
      serve([renamed, ...fillers]);

      await run();
      await expectCarried();
    }, skip: !sqliteAvailable);
  });
}
