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
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';

import '../../../../helpers/test_database.dart';

/// An approved large removal covers exactly the items it showed (#1522).
void main() {
  group('a library reset keeps', resetKeepsTests);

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
                  serverId: const Value(1),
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
                serverId: const Value(1),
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
              serverId: const Value(1),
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

final _likedAt = DateTime.utc(2026, 9, 5);

Song _song(
  String id,
  String albumId, {
  bool liked = false,
  int? rating,
  String? mbid,
}) => Song(
  id: id,
  title: id,
  album: 'N $albumId',
  albumId: albumId,
  artistId: 'ar',
  artist: 'ar',
  duration: 100,
  musicBrainzId: mbid,
  genres: const [],
  starred: liked ? _likedAt : null,
  userRating: rating,
);

Album _album(
  String id,
  List<Song> songs, {
  String? name,
  bool liked = false,
  int? rating,
  String artist = 'ar',
}) => Album(
  id: id,
  name: name ?? 'N $id',
  artistId: artist,
  artist: artist,
  year: 2001,
  songCount: songs.length,
  duration: 100 * songs.length,
  starred: liked ? _likedAt : null,
  userRating: rating,
  songs: songs,
);

/// #1501 #1496 #1508: what was liked or rated when the library cache was reset
/// is still there, or listed in Unavailable Items.
void resetKeepsTests() {
  late NavisDatabase database;
  late FakeLibrarySyncApi api;
  late DriftLibrarySyncEngine engine;

  setUp(() async {
    database = createTestDatabase();
    api = FakeLibrarySyncApi();
    engine = serialDriftEngine(
      api: api,
      database: database,
      repository: await seedSyncSession(database),
    );
  });
  tearDown(() => database.close());

  final fillers = [
    for (var i = 1; i <= 30; i++)
      _album('fill-$i', [_song('fs-$i', 'fill-$i')], artist: 'fa-$i'),
  ];

  /// [sayNothing]: no answer but `getStarred2` carries a like or a rating.
  void server(
    List<Album> albums, {
    bool sayNothing = false,
    List<Artist> likedArtists = const [],
  }) {
    final all = [...albums, ...fillers];
    final bare = [
      for (final a in all)
        a.copyWith(
          songs: const <Song>[],
          userRating: sayNothing ? null : a.userRating,
          starred: sayNothing ? null : a.starred,
        ),
    ];
    final artists = [
      for (final id in {for (final a in all) a.artistId!})
        Artist(
          id: id,
          name: 'N $id',
          albumCount: bare.where((a) => a.artistId == id).length,
          starred: likedArtists.where((a) => a.id == id).firstOrNull?.starred,
        ),
    ];
    api.fastPathPages[0] = bare;
    api.albumDetails
      ..clear()
      ..addAll({
        for (final a in all)
          a.id: a.copyWith(
            userRating: sayNothing ? null : a.userRating,
            starred: sayNothing ? null : a.starred,
            songs: [
              for (final s in a.songs)
                s.copyWith(
                  userRating: sayNothing ? null : s.userRating,
                  starred: sayNothing ? null : s.starred,
                ),
            ],
          ),
      });
    api.artists
      ..clear()
      ..addAll(artists);
    api.artistDetails
      ..clear()
      ..addAll({
        for (final a in artists)
          a.id: a.copyWith(
            albums: bare.where((b) => b.artistId == a.id).toList(),
          ),
      });
    api.indexes = Indexes(
      lastModified: DateTime.now(),
      indexes: [IndexesIndex(name: 'A', artists: artists)],
    );
    api.starredContent = StarredContent(
      albums: [
        for (final a in all)
          if (a.starred != null) a,
      ],
      artists: likedArtists,
      songs: [
        for (final a in all)
          for (final s in a.songs)
            if (s.starred != null) s,
      ],
    );
  }

  Future<void> run([
    LibrarySyncPlanKind kind = LibrarySyncPlanKind.fullRepair,
    LibrarySyncTarget target = const LibrarySyncTarget.catalog(),
  ]) async {
    final state = await engine.executeSyncPlan(
      syncPlanForTest(kind, target: target),
    );
    expect(
      state.status,
      LibrarySyncStatus.succeeded,
      reason: state.errorMessage,
    );
  }

  Future<void> delta() => run(LibrarySyncPlanKind.deltaReconcile);
  Future<void> starredSync() => run(
    LibrarySyncPlanKind.targetedHydration,
    const LibrarySyncTarget.starred(),
  );
  Future<void> reset() => database.libraryDao.clearLibraryData();

  Future<SongsTableData?> song(String id) =>
      database.libraryDao.getSongById(id);
  Future<AlbumsTableData?> album(String id) =>
      database.libraryDao.getAlbumById(id);
  Future<List<String>> entries() async => [
    for (final r
        in await database.select(database.libraryRecoveryReviewTable).get())
      '${r.entityType} ${r.oldId} ${r.reason} ${r.disposition}',
  ]..sort();
  Future<void> review(String id, String disposition) =>
      database.customStatement(
        'INSERT INTO library_recovery_review (server_id, entity_type, old_id, '
        'reason, disposition, created_at, updated_at) '
        "VALUES (1, 'song', ?, 'ambiguousMatch', ?, 1, 1)",
        [id, disposition],
      );
  Future<void> played(String id) => database.customStatement(
    'INSERT INTO play_history (song_id, played_at) VALUES (?, 1)',
    [id],
  );

  for (final resetFirst in [false, true]) {
    test('a Match Flow follows new song ids, reset=$resetFirst', () async {
      Album issued(String one, String two) => _album('a', [
        _song(one, 'a').copyWith(title: 'Part One'),
        _song(two, 'a').copyWith(title: 'Part Two'),
      ]);
      server([issued('p', 'q')]);
      await run();
      final flow = await database.matchFlowDao.createFlow();
      await database.matchFlowDao.addSong(flow, 'p');
      await database.matchFlowDao.addSong(flow, 'q');

      server([issued('n1', 'n2')]);
      if (resetFirst) await reset();
      await run();

      final songs = (await database.matchFlowDao.watchFlowsWithSongs().first)
          .single
          .songs;
      expect(
        [for (final e in songs) '${e.link.songId} ${e.song?.title}'],
        ['n1 Part One', 'n2 Part Two'],
      );
    });
  }

  test('a waiting download follows the rebuild (#1829)', () async {
    server([
      _album('a', [_song('stays', 'a'), _song('gone', 'a')]),
    ]);
    await run();
    for (final id in ['stays', 'gone']) {
      await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: Value(id),
          status: DownloadStatus.paused,
          addedAt: _likedAt,
        ),
      );
    }
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: 'ext-x',
        title: 'ext-x',
        serverId: const Value(1),
        isExternal: const Value(true),
      ),
    ]);
    await database.downloadQueueDao.enqueue(
      DownloadQueueTableCompanion.insert(
        songId: const Value('ext-x'),
        status: DownloadStatus.paused,
        addedAt: _likedAt,
      ),
    );
    await reset();
    server([
      _album('a', [_song('stays', 'a')]),
    ]);
    await run();

    final stays = (await song('stays'))!;
    expect(stays.isProvisional, isFalse);
    expect(stays.catalogAvailability, isNull);
    // Hidden, so the queue drops its entry as for any deleted song.
    expect((await song('gone'))?.serverDeletedAt, isNotNull);
    expect(await database.libraryDao.searchSongsLocal('gone'), isEmpty);
    expect(await entries(), isEmpty);
    expect(
      await database.select(database.downloadQueueTable).get(),
      hasLength(3),
    );
    expect(await song('ext-x'), isNotNull);

    // The entries end: nothing of an unavailable song shows afterwards.
    await database.delete(database.downloadQueueTable).go();
    await run();
    expect((await song('gone'))?.serverDeletedAt, isNotNull);
    expect(await database.libraryDao.searchSongsLocal('gone'), isEmpty);
    expect(await entries(), isEmpty);
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect(await song('ext-x'), isNull);
  });

  test('what the server dropped before a check is listed', () async {
    server(
      [
        _album('a', [
          _song('s1', 'a', liked: true),
          _song('s2', 'a', rating: 4),
          _song('s3', 'a', liked: true, mbid: 'm'),
          _song('s0', 'a'),
        ]),
        _album('b', [_song('t1', 'b')], liked: true),
        _album('c', [_song('u1', 'c')], rating: 3),
      ],
      likedArtists: [Artist(id: 'ar', name: 'N ar', starred: _likedAt)],
    );
    await run();
    await starredSync();

    server([
      _album('a', [_song('n3', 'a', mbid: 'm'), _song('s0', 'a')]),
    ]);
    await reset();
    await run();

    expect(await entries(), [
      'album b missingFromCatalog pending',
      'album c missingFromCatalog pending',
      'song s1 missingFromCatalog pending',
      'song s2 missingFromCatalog pending',
    ]);
    expect((await song('s1'))!.starred, isNotNull);
    expect((await song('s2'))!.userRating, 4);
    expect((await song('n3'))!.starred, isNotNull);
    expect((await album('b'))!.starred, isNotNull);
    expect((await album('c'))!.userRating, 3);
  });

  test(
    'rated and liked albums and a liked artist survive a quick check',
    () async {
      server(
        [
          _album('a', [_song('s1', 'a')]),
          _album('c', [_song('u1', 'c')], rating: 3, artist: 'gone'),
          _album('d', [_song('v1', 'd')], liked: true, artist: 'gone'),
        ],
        likedArtists: [Artist(id: 'gone', name: 'N gone', starred: _likedAt)],
      );
      await run();
      await starredSync();
      server([
        _album('a', [_song('s1', 'a')]),
      ]);
      await reset();

      Future<void> kept() async {
        expect((await album('c'))?.userRating, 3);
        expect((await album('d'))?.starred, isNotNull);
        expect(
          (await database.libraryDao.getArtistById('gone'))?.starred,
          isNotNull,
        );
      }

      await kept();
      await delta();
      await kept();
      await run();
      await kept();
      expect(await entries(), [
        'album c missingFromCatalog pending',
        'album d missingFromCatalog pending',
        'artist gone missingFromCatalog pending',
      ]);
      // The rebuild is over: Unavailable Items may act on them.
      expect((await album('c'))!.catalogAvailability, isNull);
      expect((await album('d'))!.catalogAvailability, isNull);
      expect(
        (await database.libraryDao.getArtistById('gone'))!.catalogAvailability,
        isNull,
      );
    },
  );

  for (final twice in [false, true]) {
    for (final starredFirst in [false, true]) {
      test('nothing is lost on a server that leaves the fields out '
          '(reset twice: $twice, starred first: $starredFirst)', () async {
        final library = [
          _album('a', [
            _song('s1', 'a', liked: true),
            _song('s2', 'a'),
          ], liked: true),
          _album('c', [_song('u1', 'c')]),
        ];
        server(library, sayNothing: true);
        await run();
        await starredSync();
        // Rated in Navis and delivered.
        await database.starSyncDao.setRating(
          itemId: 's2',
          itemType: 'song',
          rating: 4,
        );
        await database.starSyncDao.setRating(
          itemId: 'c',
          itemType: 'album',
          rating: 3,
        );
        for (final a in await database.starSyncDao.getPendingActions()) {
          await database.starSyncDao.removeAction(a.id);
        }
        await database.delete(database.librarySyncLocalMutationsTable).go();

        await reset();
        if (twice) await reset();
        if (starredFirst) await starredSync();
        await delta();
        await run();

        expect((await song('s1'))!.starred, isNotNull);
        expect((await song('s2'))!.userRating, 4);
        expect((await album('a'))!.starred, isNotNull);
        expect((await album('c'))!.userRating, 3);
        expect(await entries(), isEmpty);
      });
    }
  }

  test('a rating removed elsewhere across a reset is removed', () async {
    server([
      _album('a', [
        _song('s1', 'a', rating: 5),
        _song('s2', 'a', rating: 2),
      ], rating: 4),
      _album('c', [_song('u1', 'c')], rating: 3),
    ]);
    await run();
    server([
      _album('a', [_song('s1', 'a'), _song('s2', 'a', rating: 2)]),
      _album('c', [_song('u1', 'c')], rating: 3),
    ]);
    await reset();
    await delta();
    await run();

    expect((await song('s1'))!.userRating ?? 0, 0);
    expect((await song('s2'))!.userRating, 2);
    expect((await album('a'))!.userRating ?? 0, 0);
    expect((await album('c'))!.userRating, 3);
    expect(await entries(), isEmpty);
  });

  // #1496: the twin was there all along, so it is not the album that left.
  for (final quickCheck in [false, true]) {
    test(
      'a like stays off a twin after a reset (quick check: $quickCheck)',
      () async {
        final twin = _album('twin', [_song('w1', 'twin')], name: 'Same');
        server([
          _album('old', [_song('s1', 'old')], name: 'Same', liked: true),
          twin,
        ]);
        await run();
        await starredSync();
        await played('s1');
        server([twin]);
        await reset();
        if (quickCheck) await delta();

        for (var i = 0; i < 2; i++) {
          await run();
          expect((await album('old'))?.starred, isNotNull);
          expect((await album('twin'))!.starred, isNull);
          expect(await entries(), ['album old missingFromCatalog pending']);
        }
      },
    );
  }

  // An artist retagged away still answers, with no albums. After a reset Navis
  // stores none for it either, which must not read as "unliked elsewhere".
  for (final wasReset in [false, true]) {
    test('a liked artist that is gone is listed (reset: $wasReset)', () async {
      final here = _album('a', [_song('s1', 'a')]);
      server(
        [
          here,
          _album('x', [_song('x1', 'x')], artist: 'X'),
        ],
        likedArtists: [Artist(id: 'X', name: 'N X', starred: _likedAt)],
      );
      await run();
      await starredSync();

      server([
        here,
        _album('x', [_song('x1', 'x')], artist: 'Y'),
      ]);
      api.artistDetails['X'] = Artist(id: 'X', name: 'N X');
      if (wasReset) await reset();
      for (var i = 0; i < 3; i++) {
        await starredSync();
      }
      await run();

      final row = (await database.libraryDao.getArtistById('X'))!;
      expect(row.starred, isNotNull);
      expect(row.catalogAvailability, isNull);
      expect(await entries(), ['artist X missingFromCatalog pending']);
    });
  }

  // A performer only the starred list names has no albums, reset or not.
  test('an unlike of a track performer still arrives after a reset', () async {
    final here = _album('a', [_song('s1', 'a')]);
    server(
      [here],
      likedArtists: [Artist(id: 'P', name: 'N P', starred: _likedAt)],
    );
    await run();
    await starredSync();
    await reset();
    server([here]);
    api.artistDetails['P'] = Artist(id: 'P', name: 'N P');
    await starredSync();
    await starredSync();

    expect((await database.libraryDao.getArtistById('P'))?.starred, isNull);
  });

  test('a closed artist entry does not hide the next loss', () async {
    final here = _album('a', [_song('s1', 'a')]);
    for (final wasReset in [false, true]) {
      server(
        [
          here,
          _album('x', [_song('x1', 'x')], artist: 'X'),
        ],
        likedArtists: [Artist(id: 'X', name: 'N X', starred: _likedAt)],
      );
      await run();
      await starredSync();
      expect(await entries(), isEmpty, reason: 'reset: $wasReset');
      await database.customStatement(
        'INSERT INTO library_recovery_review (server_id, entity_type, old_id, '
        'reason, disposition, created_at, updated_at) VALUES '
        "(1, 'artist', 'X', 'missingFromCatalog', 'removedFromLiked', 1, 1)",
      );

      server([here]);
      if (wasReset) await reset();
      await run();
      expect(await entries(), [
        'artist X missingFromCatalog pending',
      ], reason: 'reset: $wasReset');
      expect(
        (await database.libraryDao.getArtistById('X'))?.starred,
        isNotNull,
      );
    }
  });

  // #1508: an entry closed earlier must not hide the next loss.
  for (final history in [false, true]) {
    test('a closed entry does not hide a loss behind a reset '
        '(play history: $history)', () async {
      server([
        _album('a', [_song('s1', 'a', liked: true), _song('s0', 'a')]),
      ]);
      await run();
      await starredSync();
      if (history) await played('s1');
      await review('s1', 'relinked');
      server([
        _album('a', [_song('s0', 'a')]),
      ]);
      await reset();
      await run();

      expect(await entries(), ['song s1 missingFromCatalog pending']);
    });
  }

  // #1534: a song the rebuild hid stays hidden until the server lists it.
  // [legacy]: an older build stored it again as a provisional row.
  for (final back in [false, true]) {
    for (final legacy in [false, true]) {
      test('a hidden song a search finds again (back: $back, '
          'older build: $legacy)', () async {
        server([
          _album('a', [_song('s1', 'a', liked: true), _song('s0', 'a')]),
        ]);
        await run();
        await starredSync();
        await played('s1');
        server([
          _album('a', [_song('s0', 'a')]),
        ]);
        await reset();
        await run();

        await database.libraryDao.upsertProvisionalSongs([
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 's1',
            title: 's1',
            albumId: const Value('a'),
            artistId: const Value('ar'),
          ),
        ]);
        if (legacy) {
          await database.customStatement(
            'UPDATE songs SET is_provisional = 1, server_deleted_at = NULL '
            "WHERE id = 's1'",
          );
        } else {
          expect((await song('s1'))!.serverDeletedAt, isNotNull);
        }
        server([
          _album('a', [
            if (back) _song('s1', 'a', liked: true),
            _song('s0', 'a'),
          ]),
        ]);
        await delta();
        await run();

        final row = (await song('s1'))!;
        expect(row.isProvisional, isFalse);
        expect(row.serverDeletedAt, back ? isNull : isNotNull);
        expect(row.starred, isNotNull);
        expect(await entries(), [
          if (!back) 'song s1 missingFromCatalog pending',
        ]);
      });
    }
  }

  test('rows an older build hid ask for no large-removal approval', () async {
    server([
      _album('a', [_song('s0', 'a')]),
    ]);
    await run();
    await database.batch((batch) {
      batch.insertAll(database.songsTable, [
        for (var i = 0; i < 501; i++)
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'old-$i',
            title: 'old',
            starred: Value(_likedAt),
            isProvisional: const Value(true),
            catalogAvailability: const Value('confirmedMissing'),
          ),
      ]);
    });

    final state = await engine.executeSyncPlan(
      syncPlanForTest(LibrarySyncPlanKind.fullRepair),
    );

    expect(state.candidateStatus, isNull);
    expect((await song('old-0'))!.serverDeletedAt, isNotNull);
  });

  // #1832: one recording on the album and on a compilation, new ids.
  Song hit(
    String id,
    String albumId,
    String name, {
    bool liked = false,
    int track = 1,
    String artist = 'ar',
  }) => _song(id, albumId, liked: liked, mbid: 'm').copyWith(
    title: 'Hit',
    album: name,
    track: track,
    discNumber: 1,
    artist: artist,
  );
  Album holding(String albumId, Song song, {String artist = 'ar'}) =>
      _album(albumId, [song], name: song.album, artist: artist);
  Album original(String id, {bool liked = false}) =>
      holding('a', hit(id, 'a', 'Original', liked: liked));
  Album hits(String id, {bool liked = false}) =>
      holding('b', hit(id, 'b', 'Greatest Hits', liked: liked, track: 5));
  Album third(String id) => holding('x', hit(id, 'x', 'Third', track: 9));
  Future<Map<String, String>> moved() =>
      database.songIdentityDao.getAliasesFor(['old-a', 'old-b']);
  Future<List<bool>> liked(List<String> ids) async => [
    for (final id in ids) (await song(id))!.starred != null,
  ];

  Future<void> download(String id) => database
      .into(database.cachedTracksTable)
      .insert(
        CachedTracksTableCompanion.insert(
          songId: id,
          filePath: '/nowhere/$id.mp3',
          fileSize: 5,
          format: 'mp3',
          lastAccessedAt: _likedAt,
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );
  Future<List<String>> downloads() async => [
    for (final r in await database.select(database.cachedTracksTable).get())
      '${r.filePath} ${r.songId}',
  ]..sort();

  test('likes on two albums follow their own album', () async {
    server([original('old-a', liked: true), hits('old-b', liked: true)]);
    await run();
    await starredSync();

    server([original('new-a'), hits('new-b')]);
    await run();

    expect(await database.songIdentityDao.getAliasesFor(['old-a', 'old-b']), {
      'old-a': 'new-a',
      'old-b': 'new-b',
    });
    expect(await entries(), isEmpty);
    expect((await song('new-a'))!.starred, isNotNull);
    expect((await song('new-b'))!.starred, isNotNull);
  });

  test('downloads on two albums follow their own album', () async {
    server([original('old-a', liked: true), hits('old-b', liked: true)]);
    await run();
    await starredSync();
    await download('old-a');
    await download('old-b');

    server([original('new-a'), hits('new-b')]);
    await run();
    // With downloads the old rows are matched by the sync after.
    await run();

    expect(await downloads(), [
      '/nowhere/old-a.mp3 new-a',
      '/nowhere/old-b.mp3 new-b',
    ]);
    expect(await entries(), isEmpty);
  });

  test('a like from one album goes to that album', () async {
    server([original('old-a', liked: true)]);
    await run();
    await starredSync();

    server([original('new-a'), hits('new-b')]);
    await run();

    expect(await database.songIdentityDao.getAliasesFor(['old-a']), {
      'old-a': 'new-a',
    });
    expect(await entries(), isEmpty);
    expect((await song('new-a'))!.starred, isNotNull);
    expect((await song('new-b'))!.starred, isNull);
  });

  test('the copy left over is never moved to another album', () async {
    server([original('old-a', liked: true), hits('old-b', liked: true)]);
    await run();
    await starredSync();

    server([hits('new-b')]);
    List<Object>? first;
    for (var i = 1; i <= 3; i++) {
      await run();
      final now = [await moved(), await entries()];
      expect(now, first ?? now, reason: 'run $i');
      first = now;
    }
    expect(first, [
      {'old-b': 'new-b'},
      ['song old-a ambiguousMatch pending'],
    ]);

    // Its own album comes back.
    server([original('new-a'), hits('new-b')]);
    await run();
    await run();
    expect(await moved(), {'old-a': 'new-a', 'old-b': 'new-b'});
    expect(await entries(), isEmpty);
  });

  test('albums opened one by one never give a like to a third', () async {
    server([original('old-a', liked: true), hits('old-b', liked: true)]);
    await run();
    await starredSync();
    await reset();

    server([original('new-a'), hits('new-b'), third('new-x')]);
    Future<void> open(String albumId) => run(
      LibrarySyncPlanKind.targetedHydration,
      LibrarySyncTarget.album(albumId),
    );
    await open('b');
    expect(await moved(), {'old-b': 'new-b'});
    await open('x');
    expect(await moved(), {'old-b': 'new-b'});
    expect(await liked(['new-x']), [false]);
    await open('a');
    expect(await moved(), {'old-a': 'new-a', 'old-b': 'new-b'});
  });

  test('a various-artists album of the same name is a question', () async {
    server([
      holding('a', hit('old-a', 'a', 'Greatest Hits', liked: true, track: 3)),
    ]);
    await run();
    await starredSync();

    server([
      holding('a', hit('new-a', 'a', 'Greatest Hits (Remastered)', track: 3)),
      holding('v', hit('new-v', 'v', 'Greatest Hits', track: 7), artist: 'va'),
    ]);
    await run();
    await run();

    expect(await moved(), isEmpty);
    expect(await entries(), ['song old-a ambiguousMatch pending']);
    expect(await liked(['new-a', 'new-v']), [false, false]);
  });

  test('another artist on an album of the same name is a question', () async {
    Album by(String albumId, String id, String artist, int track) => holding(
      albumId,
      hit(
        id,
        albumId,
        'Greatest Hits',
        liked: id.startsWith('old'),
        track: track,
        artist: artist,
      ),
    );
    server([by('a', 'old-a', 'x', 3), by('b', 'old-b', 'y', 5)]);
    await run();
    await starredSync();

    server([by('b', 'new-b', 'y', 3)]);
    await run();
    await run();

    expect(await moved(), isEmpty);
    expect(await entries(), [
      'song old-a ambiguousMatch pending',
      'song old-b ambiguousMatch pending',
    ]);
    expect(await liked(['new-b']), [false]);
  });

  test('a renamed album takes its like along', () async {
    server([original('old-a', liked: true)]);
    await run();
    await starredSync();

    server([holding('a', hit('new-a', 'a', 'Original (Remastered)'))]);
    await run();

    expect(await moved(), {'old-a': 'new-a'});
    expect(await entries(), isEmpty);
    expect(await liked(['new-a']), [true]);
  });

  test('a recording id on an unrelated song moves no like', () async {
    server([original('s', liked: true)]);
    await run();
    await starredSync();

    server([
      _album('z', [
        _song('t', 'z', mbid: 'm').copyWith(title: 'Other', duration: 400),
      ]),
    ]);
    await run();
    await run();

    expect(await database.songIdentityDao.getAliasesFor(['s']), isEmpty);
    expect((await song('t'))!.starred, isNull);
    expect(await entries(), ['song s ambiguousMatch pending']);
  });
}
