import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';

import '../../../../helpers/test_database.dart';

/// An approved large removal covers exactly the items it showed (#1522).
void main() {
  group('held removal approval', () {
    late NavisDatabase database;
    late ServerConfigRepository repository;
    late FakeLibrarySyncApi api;
    late DriftLibrarySyncEngine engine;

    DriftLibrarySyncEngine newEngine() =>
        serialDriftEngine(api: api, database: database, repository: repository);

    setUp(() async {
      database = NavisDatabase(
        NativeDatabase.memory(setup: registerSearchFoldFunction),
      );
      repository = ServerConfigRepository(
        database,
        credentials: FakeSyncCredentialStore(),
      );
      api = FakeLibrarySyncApi();
      engine = newEngine();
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

    /// Artists a0..a9, each with album b$i holding song s$i; album b9 also
    /// holds songs x0 and b1; artist `lone` and album `bare` hold nothing.
    void serve([
      Set<String> gone = const {},
      Set<String> goneSongs = const {},
    ]) {
      final albums = <Album>[
        for (var i = 0; i < 10; i++)
          Album(
            id: 'b$i',
            name: 'Album $i',
            artistId: 'a$i',
            songs: [
              for (final id in [
                's$i',
                if (i == 9) ...['x0', 'b1'],
              ])
                if (!(id == 's$i' ? gone : goneSongs).contains(id))
                  Song(id: id, title: id, albumId: 'b$i', artistId: 'a$i'),
            ],
          ),
        const Album(id: 'bare', name: 'Bare', artistId: 'a9', songs: []),
      ].where((album) => !gone.contains(album.id)).toList();
      api.artists
        ..clear()
        ..addAll([
          for (final id in [for (var i = 0; i < 10; i++) 'a$i', 'lone'])
            if (!gone.contains(id)) Artist(id: id, name: 'Artist $id'),
        ]);
      api.fastPathPages[0] = albums;
      api.albumDetails
        ..clear()
        ..addAll({for (final album in albums) album.id: album});
    }

    /// Artists, albums and songs numbered [from] to [to], inclusive.
    Set<String> items(int from, int to) => {
      for (var i = from; i <= to; i++) ...['a$i', 'b$i', 's$i'],
    };

    Future<LibrarySyncState> run([SyncExecutionPlan? plan]) =>
        engine.executeSyncPlan(
          plan ?? syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

    Future<SyncExecutionPlan> dialog() => repairPlanAfterDialog(database);

    Future<Set<String>> stored() async => {
      for (final row in await database.select(database.artistsTable).get())
        row.id,
      for (final row in await database.select(database.albumsTable).get())
        row.id,
      for (final row in await database.select(database.songsTable).get())
        row.id,
    };

    Future<List<LibrarySyncWorkTableData>> lists() => (database.select(
      database.librarySyncWorkTable,
    )..where((row) => row.kind.equals('heldDeletion'))).get();

    void expectHeld(LibrarySyncState state) =>
        expect(state.candidateStatus, 'awaitingDeletionConfirmation');

    /// A committed catalog, then a held removal of items 0 to 4.
    Future<Set<String>> hold() async {
      serve();
      expect((await run()).candidateStatus, isNull);
      final all = await stored();
      serve(items(0, 4));
      expectHeld(await run());
      expect(await stored(), all);
      return all;
    }

    /// The server's song index (search3): what [serve] serves, plus [extra].
    void index([List<String> extra = const []]) {
      api.bulkSongPages[0] = [
        for (final album in api.albumDetails.values) ...album.songs,
        for (final id in extra) Song(id: id, title: id, albumId: 'b${id[1]}'),
      ];
    }

    Future<int> heldCount() async =>
        (await database.librarySyncDao.getOrCreateState(1))
            .deletionCandidateCount;

    group('songs the index still lists under a removed album (#1529)', () {
      const listed = ['s0', 's1', 's2'];
      // b1 is also the id of a song that stays.
      final removed = items(0, 2)..remove('b1');

      /// A committed catalog, then the server drops items 0 to 2.
      Future<Set<String>> drop({required bool stillListed}) async {
        serve();
        index();
        expect((await run()).candidateStatus, isNull);
        final all = await stored();
        serve(items(0, 2));
        index(stillListed ? listed : const []);
        api.calls.clear();
        expectHeld(await run());
        expect(api.calls, contains(startsWith('searchSongsPage')));
        return all;
      }

      test('are counted, and approval removes what was counted', () async {
        final all = await drop(stillListed: true);
        // Three artists, three albums, three songs.
        expect(await heldCount(), 9);

        expect((await run(await dialog())).candidateStatus, isNull);
        expect(await stored(), all.difference(removed));
      }, skip: !sqliteAvailable);

      for (final atHold in [true, false]) {
        test('listed only ${atHold ? 'at the hold' : 'at the approval'} '
            'needs no second approval', () async {
          final all = await drop(stillListed: atHold);
          final approval = await dialog();
          index(atHold ? const [] : listed);

          expect((await run(approval)).candidateStatus, isNull);
          expect(await stored(), all.difference(removed));
        }, skip: !sqliteAvailable);
      }

      test(
        'a provisional one is counted like the approval removes it',
        () async {
          await drop(stillListed: true);
          await database
              .into(database.songsTable)
              .insert(
                SongsTableCompanion.insert(
                  id: 'p0',
                  title: 'Unowned',
                  albumId: const Value('b0'),
                  artistId: const Value('a0'),
                  isProvisional: const Value(true),
                ),
              );

          expectHeld(await run(await dialog()));
          expect(await heldCount(), 10);
          expect((await run(await dialog())).candidateStatus, isNull);
          expect(await stored(), isNot(contains('p0')));
        },
        skip: !sqliteAvailable,
      );

      test('a new one the dialog did not show holds again', () async {
        await drop(stillListed: true);
        final approval = await dialog();
        await database
            .into(database.songsTable)
            .insert(
              SongsTableCompanion.insert(
                id: 's0new',
                title: 'New',
                albumId: const Value('b0'),
                artistId: const Value('a0'),
              ),
            );
        index([...listed, 's0new']);

        expectHeld(await run(approval));
        expect(await stored(), contains('s0new'));
        expect(await heldCount(), 10);
      }, skip: !sqliteAvailable);

      test('a song staged under a new album is not counted', () async {
        serve();
        index();
        expect((await run()).candidateStatus, isNull);
        serve(items(0, 2));
        const moved = Album(
          id: 'new',
          name: 'New',
          artistId: 'a9',
          songs: [Song(id: 's0', title: 's0', albumId: 'new', artistId: 'a9')],
        );
        api.fastPathPages[0] = [...api.fastPathPages[0]!, moved];
        api.albumDetails['new'] = moved;
        index();

        expectHeld(await run());
        expect(await heldCount(), 8);
        expect((await run(await dialog())).candidateStatus, isNull);
        expect(await stored(), contains('s0'));
      }, skip: !sqliteAvailable);

      test('count towards the 500 song limit', () async {
        final albums = [
          Album(
            id: 'big',
            name: 'Big',
            artistId: 'a',
            songs: [
              for (var i = 0; i < 501; i++)
                Song(id: 'big-$i', title: '$i', albumId: 'big', artistId: 'a'),
            ],
          ),
          for (var i = 0; i < 10; i++)
            Album(
              id: 'c$i',
              name: 'C$i',
              artistId: 'a',
              songs: [
                Song(id: 'c-$i', title: '$i', albumId: 'c$i', artistId: 'a'),
              ],
            ),
        ];
        api.artists.add(const Artist(id: 'a', name: 'A'));
        api.fastPathPages[0] = albums;
        api.albumDetails.addAll({for (final a in albums) a.id: a});
        index();
        expect((await run()).candidateStatus, isNull);
        // One album in eleven is under the album limit.
        api.fastPathPages[0] = albums.sublist(1);
        api.albumDetails.remove('big');

        expectHeld(await run());
        expect(await heldCount(), 502);
        expect((await run(await dialog())).candidateStatus, isNull);
        expect(await database.select(database.songsTable).get(), hasLength(10));
      }, skip: !sqliteAvailable);
    });

    test(
      'items found again before the approval: one approval applies the rest',
      () async {
        final all = await hold();
        final approval = await dialog();
        serve(items(1, 4));

        expect((await run(approval)).candidateStatus, isNull);

        // b1 is also the id of a song that stays.
        expect(await stored(), all.difference(items(1, 4)..remove('b1')));
        expect(await lists(), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    for (final (label, extra) in [
      ('song', 'x0'),
      ('album', 'bare'),
      ('artist', 'lone'),
      // Types are separate: this song has the id of an approved album.
      ('song with the id of an approved album', 'b1'),
    ]) {
      final extraSong = extra == 'x0' || extra == 'b1';
      test('a new $label holds again with the new set', () async {
        final all = await hold();
        // x0 and b1 are the extra songs of b9, the rest goes by its own id.
        serve({...items(1, 4), if (!extraSong) extra}, {if (extraSong) extra});

        expectHeld(await run(await dialog()));
        expect(await stored(), all);

        expect((await run(await dialog())).candidateStatus, isNull);
        expect(await lists(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    test('the approval survives a restart and old work pruning', () async {
      await hold();
      await database.librarySyncDao.pruneCompletedBefore(
        DateTime.now().add(const Duration(days: 30)),
      );
      expect(
        await database.librarySyncDao.countPendingWork(1),
        0,
        reason: 'the stored lists are no work to run',
      );
      engine = newEngine();
      serve(items(1, 4));

      expect((await run(await dialog())).candidateStatus, isNull);
    }, skip: !sqliteAvailable);

    test('a confirming run that defers keeps the approval', () async {
      await hold();
      final approval = await dialog();
      serve(items(1, 4));
      api.scanStatusQueue.add(const ScanStatus(scanning: true, count: 1));
      expectHeld(await run(approval));
      expect(await lists(), hasLength(1));
      api.scanStatusQueue.clear();

      expect((await run(approval)).candidateStatus, isNull);
    }, skip: !sqliteAvailable);

    for (final (label, payload) in [
      ('without stored lists', null),
      ('with unreadable stored lists', 'not json'),
      (
        'with stored lists of another hold',
        // Covers every id still missing: only the fingerprint rules it out.
        '{"fingerprint":"old","artists":["a1","a2","a3","a4"],'
            '"albums":["b1","b2","b3","b4"],"songs":["s1","s2","s3","s4"]}',
      ),
    ]) {
      test('a hold $label needs the same set', () async {
        await hold();
        final row = database.librarySyncWorkTable;
        final ours = database.update(row)
          ..where((t) => t.kind.equals('heldDeletion'));
        if (payload == null) {
          await (database.delete(
            row,
          )..where((t) => t.kind.equals('heldDeletion'))).go();
        } else {
          await ours.write(
            LibrarySyncWorkTableCompanion(checkpointJson: Value(payload)),
          );
        }
        final approval = await dialog();
        serve(items(1, 4));
        expectHeld(await run(approval));

        expect((await run(await dialog())).candidateStatus, isNull);
      }, skip: !sqliteAvailable);
    }

    test('after Discard a new hold rejects the old approval', () async {
      final all = await hold();
      final old = await dialog();
      final held = await database.librarySyncDao.getOrCreateState(1);
      expect(
        await database.librarySyncDao.discardAwaitingRepairCandidate(
          serverId: 1,
          generation: held.candidateGeneration!,
        ),
        isTrue,
      );
      expect(await lists(), isEmpty);
      serve(items(5, 8));
      expectHeld(await run());

      serve(items(1, 4));
      expectHeld(await run(old));
      expect(await stored(), all);
    }, skip: !sqliteAvailable);

    test('a run that holds another set replaces the approval', () async {
      final all = await hold();
      final old = await dialog();
      serve(items(5, 8));
      expectHeld(await run());
      expect(await lists(), hasLength(1));

      serve(items(1, 4));
      expectHeld(await run(old));
      expect(await stored(), all);
    }, skip: !sqliteAvailable);

    test('a run that starts another generation drops the lists', () async {
      await hold();
      // Too old to resume without an approval.
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          candidateStartedAt: Value(
            DateTime.now().subtract(const Duration(days: 2)),
          ),
        ),
      );
      // It fails before it can hold again or promote.
      api.getArtistsError = Exception('offline');
      await run();

      final state = await database.librarySyncDao.getOrCreateState(1);
      expect(state.candidateStatus, 'collecting', reason: 'not promoted');
      expect(await lists(), isEmpty);
    }, skip: !sqliteAvailable);

    test('a deferred run that no longer needs the hold drops it', () async {
      await hold();
      serve();
      api.scanStatusQueue.add(const ScanStatus(scanning: true, count: 1));
      final state = await run();

      expect(state.candidateStatus, 'collecting');
      expect(
        (await database.librarySyncDao.getOrCreateState(1))
            .deletionCandidateCount,
        0,
      );
      expect(await lists(), isEmpty);
    }, skip: !sqliteAvailable);

    test('diagnostics leave the stored lists out', () async {
      await hold();
      final rows = await database.select(database.librarySyncWorkTable).get();
      expect(await lists(), hasLength(1));

      expect(
        await database.librarySyncDao.countReportedWork(),
        rows.length - 1,
      );
      final summary = await database.librarySyncDao.getWorkSummary(
        1,
        DateTime.now(),
      );
      expect(
        summary.fold<int>(0, (sum, row) => sum + (row['count']! as int)),
        rows.length - 1,
      );
    }, skip: !sqliteAvailable);

    test('a library reset drops the stored lists', () async {
      await hold();
      await LibraryCacheResetService(database: database).reset();
      expect(await lists(), isEmpty);
    }, skip: !sqliteAvailable);

    test('20,000 held songs take one row', () async {
      Album album(int from) => Album(
        id: 'big',
        name: 'Big',
        artistId: 'a',
        songs: [
          for (var i = from; i < 20010; i++)
            Song(id: 'song-$i', title: '$i', albumId: 'big', artistId: 'a'),
        ],
      );
      api.artists.add(const Artist(id: 'a', name: 'A'));
      api.fastPathPages[0] = [album(20000)];
      api.albumDetails['big'] = album(20000);
      await run();
      await database.batch((batch) {
        batch.insertAll(database.songsTable, [
          for (var i = 0; i < 20000; i++)
            SongsTableCompanion.insert(
              id: 'song-$i',
              title: '$i',
              albumId: const Value('big'),
              artistId: const Value('a'),
            ),
        ]);
      });
      expectHeld(await run());
      expect(await lists(), hasLength(1));
      api.albumDetails['big'] = album(19990);

      expect((await run(await dialog())).candidateStatus, isNull);
      expect(await database.select(database.songsTable).get(), hasLength(20));
    }, skip: !sqliteAvailable);
  });
}
