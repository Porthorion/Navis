// #1483: songs that leave an album while the server keeps reporting its old,
// too high song count. A short getAlbum answer removes songs only when the
// previous snapshot got the same one, or a finished, complete search3 index of
// the run lists the same ids. An index listing a song the answer omits, complete
// or not, rejects it either way.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/api/sync_request_scope.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/test_database.dart';

const snapshot = LibrarySyncPlanKind.catalogSnapshot;
const repair = LibrarySyncPlanKind.fullRepair;
const delta = LibrarySyncPlanKind.deltaReconcile;

/// How the fake server's search3 behaves.
enum Index { none, finished, repeating, capped }

/// The fake, with a search3 page that can fail.
class _Api extends FakeLibrarySyncApi {
  int? failOffset;

  @override
  Future<SearchResult3> searchSongsPage({
    required String query,
    required int size,
    required int offset,
  }) async {
    // The one-song probe page is not failed.
    if (size != 1 && offset == failOffset) {
      throw TimeoutException('page timed out');
    }
    return await super.searchSongsPage(
      query: query,
      size: size,
      offset: offset,
    );
  }
}

void main() {
  late NavisDatabase db;
  late _Api api;
  late DriftLibrarySyncEngine engine;

  // n1 is s1 under a new id: the same recording MBID, in another album.
  Song song(String id, String albumId, {bool liked = false}) => Song(
    id: id,
    title: id == 'n1' ? 's1' : id,
    album: 'N $albumId',
    albumId: albumId,
    artistId: 'ar',
    artist: 'N ar',
    duration: 100,
    genres: const [],
    musicBrainzId: id == 'n1' || id == 's1' ? 'mbid-1' : null,
    starred: liked ? DateTime.utc(2026, 9, 5) : null,
  );

  Album album(String id, List<Song> songs, {int? count}) => Album(
    id: id,
    name: 'N $id',
    artistId: 'ar',
    artist: 'N ar',
    songCount: count ?? songs.length,
    duration: 100,
    songs: songs,
  );

  // Enough albums for the engine (write chunk 4) to use search3.
  final fillers = [
    for (var i = 0; i < 10; i++) album('fill$i', [song('fs$i', 'fill$i')]),
  ];

  void server(List<Album> albums, {Index index = Index.none}) {
    final all = [...albums, ...fillers];
    final bare = [for (final a in all) a.copyWith(songs: const <Song>[])];
    final artist = Artist(id: 'ar', name: 'N ar', albumCount: all.length);
    api.fastPathPages[0] = bare;
    api.albumDetails
      ..clear()
      ..addAll({for (final a in all) a.id: a});
    api.artists
      ..clear()
      ..add(artist);
    api.artistDetails['ar'] = artist.copyWith(albums: bare);
    api.indexes = Indexes(
      lastModified: DateTime.now(),
      indexes: [
        IndexesIndex(name: 'A', artists: [artist]),
      ],
    );
    final songs = [for (final a in all) ...a.songs];
    api.bulkSongPages.clear();
    switch (index) {
      case Index.none:
        break;
      case Index.finished:
        api.bulkSongPages[0] = songs;
      case Index.repeating:
        api.bulkSongPages[0] = songs;
        api.bulkSongPages[songs.length] = songs;
      case Index.capped:
        // Stops short of the last album.
        api.bulkSongPages[0] = songs.sublist(0, songs.length - 1);
    }
    api.starredContent = StarredContent(
      songs: [
        for (final s in songs)
          if (s.starred != null) s,
      ],
    );
  }

  Future<LibrarySyncState> run([LibrarySyncPlanKind kind = snapshot]) async {
    api.calls.clear();
    final state = await engine.executeSyncPlan(syncPlanForTest(kind));
    expect(state.status, LibrarySyncStatus.succeeded);
    return state;
  }

  int asked(String id) => api.calls.where((c) => c == 'getAlbum:$id').length;
  Future<List<String>> strings(String sql) async => [
    for (final r in await db.customSelect(sql).get()) '${r.data.values.first}',
  ];
  Future<List<String>> live([String albumId = 'old']) => strings(
    "SELECT id FROM songs WHERE album_id = '$albumId' "
    'AND server_deleted_at IS NULL ORDER BY id',
  );
  Future<List<String>> aliases() =>
      strings("SELECT old_id || '>' || new_id FROM entity_identity_aliases");
  Future<List<String>> listed() =>
      strings('SELECT old_id FROM library_recovery_review ORDER BY old_id');
  Future<SongsTableData?> row(String id) => db.libraryDao.getSongById(id);
  Future<bool> complete([String id = 'old']) async =>
      (await db.libraryDao.getAlbumById(id))!.songsHydrated;

  setUp(() async {
    db = createTestDatabase();
    final repository = ServerConfigRepository(
      db,
      credentials: FakeSyncCredentialStore(),
    );
    await repository.save(
      ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    );
    api = _Api();
    engine = serialDriftEngine(api: api, database: db, repository: repository);
  });
  tearDown(() => db.close());

  Album dest({bool moved = false}) =>
      album('dest', [song('d1', 'dest'), if (moved) song('n1', 'dest')]);

  List<Album> before() => [
    album('old', [
      song('s1', 'old', liked: true),
      song('s2', 'old', liked: true),
      song('s3', 'old'),
      song('s4', 'old'),
    ]),
    dest(),
  ];

  /// `old` lists [ids]; its header says [count].
  List<Album> cut(List<String> ids, {int count = 4, bool moved = false}) => [
    album('old', [
      for (final id in ids) song(id, 'old', liked: id == 's2'),
    ], count: count),
    dest(moved: moved),
  ];

  /// s1 became n1 in `dest`; the header of `old` still says four.
  List<Album> movedS1() => cut(['s2', 's3', 's4'], moved: true);

  Future<void> seed({Index index = Index.none}) async {
    server(before(), index: index);
    await run();
    await engine.executeSyncPlan(
      syncPlanForTest(
        LibrarySyncPlanKind.targetedHydration,
        target: const LibrarySyncTarget.starred(),
      ),
    );
    expect((await row('s1'))!.starred, isNotNull);
  }

  Future<void> expectUntouched() async {
    expect(await live(), ['s1', 's2', 's3', 's4']);
    expect((await row('s1'))!.starred, isNotNull);
    expect(await aliases(), isEmpty);
    expect(await listed(), isEmpty);
  }

  /// The index lists every song of `old`; only getAlbum is cut.
  void indexListsAllOfOld() => api.bulkSongPages[0] = [
    ...before().first.songs,
    ...api.bulkSongPages[0]!.where((s) => s.albumId != 'old'),
  ];

  /// The like moved from s1 to n1.
  Future<void> expectRelinkedSongs() async {
    expect(await aliases(), ['s1>n1']);
    expect((await row('n1'))!.starred, isNotNull);
    expect(await listed(), isEmpty);
  }

  Future<void> expectRelinked() async {
    expect(await live(), ['s2', 's3', 's4']);
    expect(await aliases(), ['s1>n1']);
    expect((await row('n1'))!.starred, isNotNull);
    expect(await listed(), isEmpty);
    expect(await complete(), isTrue);
  }

  for (final kind in [snapshot, repair]) {
    test(
      'per album, ${kind.name}: the second same answer moves the like',
      () async {
        await seed();
        server(movedS1());
        await run(kind);
        await expectUntouched();
        expect(await live('dest'), ['d1', 'n1'], reason: 'listed songs arrive');
        expect(await complete(), isFalse);
        await run(delta);
        await run(kind);
        await expectRelinked();
      },
    );
  }

  test('search3: the like moves within one snapshot', () async {
    await seed(index: Index.finished);
    server(movedS1(), index: Index.finished);
    await run();
    await expectRelinked();
  });

  test(
    'a healed album stays stable and costs one request a snapshot',
    () async {
      for (final index in [Index.none, Index.finished]) {
        await seed(index: index);
        server(movedS1(), index: index);
        await run();
        await run();
        for (var i = 0; i < 2; i++) {
          await run(delta);
          expect(asked('old'), 0);
          await run();
          expect(asked('old'), 1);
          await expectRelinked();
        }
        await db.close();
        db = createTestDatabase();
        final repository = ServerConfigRepository(
          db,
          credentials: FakeSyncCredentialStore(),
        );
        await repository.save(
          ServerConfigModel(
            url: 'https://example.com',
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
        );
        engine = serialDriftEngine(
          api: api,
          database: db,
          repository: repository,
        );
      }
    },
  );

  for (final index in [Index.repeating, Index.capped]) {
    // Snapshots reuse the album; Repair Library asks it.
    test('a ${index.name} search3 index is no evidence', () async {
      await seed(index: Index.finished);
      server(movedS1(), index: index);
      for (var i = 0; i < 2; i++) {
        await run();
        expect(asked('old'), 0);
        await expectUntouched();
      }
      await run(repair);
      await expectUntouched();
      await run(repair);
      await expectRelinked();
    });

    test('a ${index.name} search3 index costs no extra getAlbum', () async {
      final albums = [
        for (var i = 0; i < 10; i++)
          album('a$i', [song('x$i', 'a$i'), song('y$i', 'a$i')]),
      ];
      server(albums, index: Index.finished);
      await run();
      server(albums, index: Index.finished);
      final listed = [
        for (final s in api.bulkSongPages[0]!)
          if (!s.id.startsWith('y')) s,
      ];
      api.bulkSongPages[0] = listed;
      if (index == Index.capped) {
        listed.removeLast();
      } else {
        api.bulkSongPages[listed.length] = listed;
      }
      await run();
      expect(api.calls.where((c) => c.startsWith('getAlbum:')), isEmpty);
    });
  }

  test('an index cut at the page limit is no evidence', () async {
    await seed(index: Index.finished);
    server(movedS1(), index: Index.finished);
    final first = api.bulkSongPages[0]!.length;
    for (var i = 0; i < 200; i++) {
      api.bulkSongPages[first + i] = [song('g$i', 'ghost')];
    }
    await run();
    // The probe and 200 pages; the empty one past them is never read.
    expect(
      api.calls.where((c) => c.startsWith('searchSongsPage:')),
      hasLength(201),
    );
    expect(asked('old'), 0);
    await expectUntouched();
  });

  // A server that cuts getAlbum at the same place every time.
  test('an index listing the omitted songs beats the same cut twice', () async {
    await seed(index: Index.finished);
    for (var i = 0; i < 2; i++) {
      server(cut(['s3'], count: 5), index: Index.finished);
      indexListsAllOfOld();
      await run();
      expect(asked('old'), 1);
      await expectUntouched();
    }
    // Nor did those answers become evidence for a run without an index.
    server(cut(['s3'], count: 5));
    await run();
    expect(asked('old'), 1);
    await expectUntouched();
  });

  // Another album is missing from it, so the index is not complete.
  test('an incomplete index listing the omitted songs beats two repairs that '
      'got the same cut', () async {
    await seed();
    for (var i = 0; i < 2; i++) {
      server(cut(['s3'], count: 5), index: Index.capped);
      indexListsAllOfOld();
      await run(repair);
      expect(asked('old'), 1);
      await expectUntouched();
    }
  });

  test('a run cancelled during the asks is no evidence', () async {
    await seed();
    server(movedS1());
    api.calls.clear();
    final gate = api.albumGates['fill9'] = Completer<void>();
    final running = engine.executeSyncPlan(syncPlanForTest(snapshot));
    while (!api.calls.contains('getAlbum:fill9')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(asked('old'), 1);
    engine.cancelSync();
    gate.complete();
    expect((await running).status, LibrarySyncStatus.cancelled);
    api.albumGates.clear();
    await run();
    await expectUntouched();
    await run();
    await expectRelinked();
  });

  test('a large removal by a short answer waits for confirmation', () async {
    List<Album> big(int listed) => [
      album('big', [
        for (var i = 0; i < listed; i++) song('b$i', 'big'),
      ], count: 510),
    ];
    server(big(510));
    await run();
    server(big(2));
    await run();
    expect(await live('big'), hasLength(510));
    for (var i = 0; i < 2; i++) {
      final held = await engine.executeSyncPlan(syncPlanForTest(snapshot));
      expect(held.candidateStatus, 'awaitingDeletionConfirmation');
      expect(await live('big'), hasLength(510));
    }
    await engine.executeSyncPlan(await repairPlanAfterDialog(db));
    expect(await live('big'), ['b0', 'b1']);
  });

  test('a song with no recording id is kept and listed; an unowned one '
      'goes', () async {
    await seed(index: Index.finished);
    server(cut(['s1', 's4']), index: Index.finished);
    await run();
    expect(await live(), ['s1', 's4']);
    expect((await row('s2'))!.starred, isNotNull);
    expect(await listed(), ['s2']);
    expect(await row('s3'), isNull);
  });

  for (final index in [Index.none, Index.finished]) {
    test('${index.name}: an answer cut elsewhere each time removes '
        'nothing', () async {
      await seed(index: index);
      for (final ids in [
        ['s2'],
        ['s3', 's4'],
        ['s2'],
        ['s1', 's3'],
      ]) {
        server(cut(ids, count: 5), index: index);
        if (index == Index.finished) indexListsAllOfOld();
        await run();
        await expectUntouched();
      }
    });

    test('${index.name}: an empty answer removes nothing', () async {
      await seed(index: index);
      server(cut(const []), index: index);
      for (var i = 0; i < 3; i++) {
        await run();
        await expectUntouched();
      }
    });

    test('${index.name}: a first sync has the listed songs', () async {
      server(movedS1(), index: index);
      await run();
      expect(await live(), ['s2', 's3', 's4']);
      expect(await complete(), index == Index.finished);
      await run();
      expect(await live(), ['s2', 's3', 's4']);
      expect(await complete(), isTrue);
    });

    test('${index.name}: the count is right again later', () async {
      await seed(index: index);
      server(movedS1(), index: index);
      await run();
      server(cut(['s2', 's3', 's4'], count: 3, moved: true), index: index);
      await run();
      await expectRelinked();
    });
  }

  // Outcome of a server that cuts at the same place twice: taken as the
  // album's content. Owned songs are kept and listed, never deleted.
  test('the same cut twice keeps the owned songs', () async {
    await seed();
    server(cut(['s3']));
    await run();
    await expectUntouched();
    await run();
    expect(await live(), ['s3']);
    expect((await row('s1'))!.starred, isNotNull);
    expect((await row('s2'))!.starred, isNotNull);
    expect(await listed(), ['s1', 's2']);
    expect(await row('s4'), isNull);
  });

  test('a new song arrives although the count matches the local one', () async {
    await seed();
    server(cut(['s2', 's3', 's5']));
    await run();
    expect(await live(), ['s1', 's2', 's3', 's4', 's5']);
    expect(await complete(), isFalse);
  });

  test('a failed run is no evidence for the next one', () async {
    await seed();
    server(movedS1());
    api.albumErrors['fill9'] = const SubsonicAuthException(message: 'denied');
    final failed = await engine.executeSyncPlan(syncPlanForTest(snapshot));
    expect(failed.status, isNot(LibrarySyncStatus.succeeded));
    expect(asked('old'), greaterThan(0));
    api.albumErrors.clear();
    await run();
    await expectUntouched();
    await run();
    await expectRelinked();
  });

  test('partly listed albums take at most half the album budget', () async {
    final albums = [
      for (var i = 0; i < 10; i++)
        album('a$i', [song('x$i', 'a$i'), song('y$i', 'a$i')]),
    ];
    server(albums, index: Index.finished);
    await run();
    // The index now lists one song of each; the albums did not change.
    api.bulkSongPages[0] = [
      for (final s in api.bulkSongPages[0]!)
        if (!s.id.startsWith('y')) s,
    ];
    api.calls.clear();
    final scope = SyncRequestScope(
      allowedEndpoints: {
        for (final endpoint in SyncEndpoint.values) ...endpoint.requestNames,
      },
      maxRequests: 1000,
      maxNewestPages: 0,
      maxAlbumHydrations: 8,
      maxResponseBytes: null,
      maxTotalBytes: null,
      maxConcurrency: 1,
      maxDuration: const Duration(minutes: 1),
      canRequest: () => true,
    );
    final state = await scope.run(
      () => engine.executeSyncPlan(syncPlanForTest(snapshot)),
    );
    expect(state.status, LibrarySyncStatus.succeeded);
    expect(api.calls.where((c) => c.startsWith('getAlbum:')), hasLength(4));
    for (var i = 0; i < 10; i++) {
      expect(await live('a$i'), ['x$i', 'y$i']);
      expect(await complete('a$i'), isTrue);
    }
  });

  for (final kind in [snapshot, repair]) {
    test('${kind.name}: an index that fails halfway still protects what it '
        'listed', () async {
      await seed(index: Index.finished);
      for (var i = 0; i < 2; i++) {
        server(cut(['s3'], count: 5), index: Index.finished);
        indexListsAllOfOld();
        api.failOffset = api.bulkSongPages[0]!.length;
        await run(kind);
        await expectUntouched();
      }
      // Nor did those answers become evidence for a run without an index.
      server(cut(['s3'], count: 5));
      await run(kind);
      await expectUntouched();
    });
  }

  /// s4 left `old` for `dest`, whose own count is too low.
  List<Album> lowDest({
    bool moved = true,
    bool liked = false,
    int oldCount = 4,
  }) => [
    album('old', [
      for (final id in ['s1', 's2', 's3']) song(id, 'old'),
      if (!moved) song('s4', 'old', liked: liked),
    ], count: oldCount),
    album('dest', [
      song('d1', 'dest'),
      if (moved) song('s4', 'dest', liked: liked),
    ], count: 1),
  ];

  Future<void> expectKept(String id, {bool liked = false}) async {
    final song = await row(id);
    expect(song, isNotNull);
    expect(song!.serverDeletedAt, isNull);
    if (liked) expect(song.starred, isNotNull);
  }

  /// The index lists [id] on a page of its own, after all the others.
  void onLaterPage(String id) {
    final all = api.bulkSongPages[0]!;
    final rest = [
      for (final s in all)
        if (s.id != id) s,
    ];
    api.bulkSongPages[0] = rest;
    api.bulkSongPages[rest.length] = [all.firstWhere((s) => s.id == id)];
  }

  for (final index in [Index.none, Index.finished]) {
    for (final liked in [false, true]) {
      test('${index.name}: a song moved to an album with a too low count stays '
          '(liked: $liked)', () async {
        server(lowDest(moved: false, liked: liked), index: index);
        await run();
        for (var i = 0; i < 3; i++) {
          server(lowDest(liked: liked), index: index);
          if (index == Index.finished) onLaterPage('s4');
          await run();
          await expectKept('s4', liked: liked);
        }
      });
    }
  }

  test('a song moved to an album with a too low count stays when the old '
      'count is right', () async {
    await seed();
    for (var i = 0; i < 2; i++) {
      server(lowDest(oldCount: 3));
      await run();
      await expectKept('s4');
    }
  });

  test('a song the index lists without an album id is not removed', () async {
    await seed(index: Index.finished);
    server(cut(['s1', 's2', 's3']), index: Index.finished);
    api.bulkSongPages[0] = [
      ...api.bulkSongPages[0]!,
      const Song(id: 's4', title: 's4'),
    ];
    await run();
    await expectKept('s4');
  });

  test('a liked song with a new id arrives from an album with a too low '
      'count', () async {
    await seed();
    for (var i = 0; i < 3; i++) {
      server([
        cut(['s2', 's3', 's4']).first,
        album('dest', [song('d1', 'dest'), song('n1', 'dest')], count: 1),
      ]);
      await run();
      expect(await live('dest'), ['d1', 'n1']);
    }
    await expectRelinkedSongs();
  });

  /// A snapshot cancelled while it waits for [albumId].
  Future<void> cancelledAt(String albumId) async {
    api.calls.clear();
    final gate = api.albumGates[albumId] = Completer<void>();
    final running = engine.executeSyncPlan(syncPlanForTest(snapshot));
    while (!api.calls.contains('getAlbum:$albumId')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    engine.cancelSync();
    gate.complete();
    expect((await running).status, LibrarySyncStatus.cancelled);
    api.albumGates.clear();
  }

  // Asked in a later chunk than `old`, so `old` is staged when cancelled.
  final zlast = album('zlast', [song('z1', 'zlast')]);

  test('a resumed run asks a cut album again', () async {
    await seed();
    server([
      ...cut(['s3']),
      zlast,
    ]);
    await run();
    await cancelledAt('zlast');
    // The server answers in full again, and so does its index.
    server([...before(), zlast], index: Index.finished);
    await run();
    await expectUntouched();
  });

  test('a resumed run without an index believes no short answer', () async {
    await seed();
    server([...movedS1(), zlast]);
    await run();
    await cancelledAt('zlast');
    await run();
    await expectUntouched();
    await run();
    await expectRelinked();
  });

  test(
    'a resumed run waits for the next snapshot, whole index or not',
    () async {
      // Stores the bulk query: a resumed run has few albums left to ask.
      await seed(index: Index.finished);
      server([...movedS1(), zlast]);
      await run();
      await cancelledAt('zlast');
      server([...movedS1(), zlast], index: Index.finished);
      await run();
      await expectUntouched();
      await run();
      await expectRelinked();
    },
  );

  test('a resumed run does not forget a healed album', () async {
    await seed();
    server([...movedS1(), zlast]);
    await run();
    await run();
    await cancelledAt('zlast');
    await run();
    await run();
    await expectRelinked();
  });

  test('a song listed elsewhere only before the cancellation stays', () async {
    await seed();
    server([...lowDest(), zlast]);
    await run();
    await cancelledAt('zlast');
    api.albumErrors['dest'] = TimeoutException('dest');
    await run();
    await expectKept('s4');
  });

  List<Album> pairs() => [
    for (var i = 0; i < 10; i++)
      album('a$i', [song('x$i', 'a$i'), song('y$i', 'a$i')]),
  ];
  void omit(Set<String> ids) => api.bulkSongPages[0] = [
    for (final s in api.bulkSongPages[0]!)
      if (!ids.contains(s.id)) s,
  ];
  int albumAsks() => api.calls.where((c) => c.startsWith('getAlbum:')).length;
  final everyY = {for (var i = 0; i < 10; i++) 'y$i'};

  test('albums an index always lists in part are asked once', () async {
    server(pairs(), index: Index.finished);
    await run();
    final asks = <int>[];
    for (var i = 0; i < 4; i++) {
      server(pairs(), index: Index.finished);
      omit(everyY);
      await run();
      asks.add(albumAsks());
    }
    expect(asks, [10, 0, 0, 0]);

    // The index lists a0 differently now.
    server(pairs(), index: Index.finished);
    omit({...everyY, 'x0'}..remove('y0'));
    await run();
    expect(albumAsks(), 1);
    expect(asked('a0'), 1);
    expect(await live('a0'), ['x0', 'y0']);
  });

  test('a remembered index listing never confirms a short answer', () async {
    server(pairs(), index: Index.finished);
    await run();
    server(pairs(), index: Index.finished);
    omit(everyY);
    await run();
    server([
      album('a0', [song('x0', 'a0')], count: 2),
      ...pairs().skip(1),
    ]);
    await run();
    expect(await live('a0'), ['x0', 'y0']);
  });

  test('a full answer clears the evidence of the one before', () async {
    await seed();
    server(movedS1());
    await run();
    server(before());
    await run();
    server(movedS1());
    await run();
    await expectUntouched();
  });

  test('a run deferred by a server scan leaves no evidence', () async {
    await seed();
    server(movedS1());
    api.scanStatus = const ScanStatus(scanning: true, count: 3);
    await engine.executeSyncPlan(syncPlanForTest(snapshot));
    await expectUntouched();
    api.scanStatus = null;
    await run();
    await expectUntouched();
    await run();
    await expectRelinked();
  });

  // The album list and getAlbum need not report the same count.
  test('a resumed run asks a cut album again when the album list agreed with '
      'the cut', () async {
    void listSaysThree() => api.fastPathPages[0] = [
      for (final a in api.fastPathPages[0]!)
        if (a.id == 'old') a.copyWith(songCount: 3) else a,
    ];
    await seed();
    server([...movedS1(), zlast]);
    listSaysThree();
    await run();
    await cancelledAt('zlast');
    // The server answers in full again.
    server([...before(), zlast]);
    listSaysThree();
    await run();
    expect(await live(), ['s1', 's2', 's3', 's4']);
    // And a server that keeps disagreeing still heals.
    for (var i = 0; i < 2; i++) {
      server([...movedS1(), zlast]);
      listSaysThree();
      await run();
    }
    await expectRelinked();
  });

  group('a count the album list reports lower', () {
    void served(Index index) {
      server(movedS1(), index: index);
      Album three(Album a) => a.id == 'old' ? a.copyWith(songCount: 3) : a;
      api.fastPathPages[0] = api.fastPathPages[0]!.map(three).toList();
      final artist = api.artistDetails['ar']!;
      api.artistDetails['ar'] = artist.copyWith(
        albums: artist.albums.map(three).toList(),
      );
    }

    Future<int?> count() async =>
        (await db.libraryDao.getAlbumById('old'))!.songCount;

    Future<void> heal() async {
      // Stores the bulk query, for the capped index below.
      await seed(index: Index.finished);
      served(Index.none);
      await run();
      await run();
      await expectRelinked();
      expect(await count(), 3);
    }

    test('stays the live one, so a delta asks nothing', () async {
      await heal();
      await run(delta);
      expect(asked('old'), 0);
      expect(await complete(), isTrue);
    });

    test('lets a capped index reuse the healed album', () async {
      await heal();
      for (var i = 0; i < 2; i++) {
        served(Index.capped);
        await run();
        expect(asked('old'), 0);
      }
    });
  });

  test('a downloaded song that left the album stays playable', () async {
    final directory = await Directory.systemTemp.createTemp('navis-1483');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File('${directory.path}/s3.flac').writeAsString('audio');
    await seed(index: Index.finished);
    await db
        .into(db.cachedTracksTable)
        .insert(
          CachedTracksTableCompanion.insert(
            songId: 's3',
            filePath: file.path,
            fileSize: 5,
            format: 'flac',
            lastAccessedAt: DateTime.utc(2026),
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
          ),
        );
    server(cut(['s1', 's2']), index: Index.finished);
    await run();
    expect(await row('s3'), isNotNull);
    expect((await db.select(db.cachedTracksTable).get()).single.songId, 's3');
    expect(file.existsSync(), isTrue);
  });

  Future<String> where(String id) async {
    final r = (await row(id))!;
    return '${r.albumId} liked=${r.starred != null} '
        'deleted=${r.serverDeletedAt != null}';
  }

  // s is in bbb. A's answer lists it too (moved between the two requests, or
  // stale). `mmm` is asked after bbb, `aaa` before it.
  for (final a in ['aaa', 'mmm']) {
    for (final count in [3, 1]) {
      Album other({required bool listsS}) => album(a, [
        song('a1', a),
        if (listsS) song('s', a, liked: true),
      ], count: listsS ? count : count - 1);
      final b = album('bbb', [
        song('b1', 'bbb'),
        song('s', 'bbb', liked: true),
      ]);
      // The list reports one song fewer for bbb than it lists.
      void lower() => api.fastPathPages[0] = [
        for (final x in api.fastPathPages[0]!)
          if (x.id == 'bbb') x.copyWith(songCount: 1) else x,
      ];

      Future<void> start() async {
        server([
          album(a, [song('a1', a)]),
          b,
          zlast,
        ]);
        await run();
        server([other(listsS: true), b, zlast]);
        lower();
      }

      test('a partial answer of $a (count $count) takes no song', () async {
        await start();
        await run();
        expect(await where('s'), 'bbb liked=true deleted=false');
      });

      test('a partial answer of $a (count $count) and a resume keep the '
          'song', () async {
        await start();
        await cancelledAt('zlast');
        server([other(listsS: false), b, zlast]);
        lower();
        await run();
        expect(await where('s'), 'bbb liked=true deleted=false');
      });
    }
  }

  test('a resumed run takes no incomplete index for a whole one', () async {
    Album zz(List<String> ids) =>
        album('zz', [for (final i in ids) song(i, 'zz')], count: 4);
    final full = ['q1', 'q2', 'q3', 'q4'];
    server([dest(), zz(full)], index: Index.finished);
    await run();
    server([dest(), zz(full)]);
    await cancelledAt('fill6');
    // The index ends without dest and the albums that run finished.
    server([
      dest(),
      zz(['q1', 'q2']),
    ]);
    api.bulkSongPages[0] = [
      for (var i = 7; i < 10; i++) song('fs$i', 'fill$i'),
      song('q1', 'zz'),
      song('q2', 'zz'),
    ];
    await run();
    expect(await live('zz'), full);
  });

  test('a resumed run keeps the album list count', () async {
    void listSaysThree() => api.fastPathPages[0] = [
      for (final a in api.fastPathPages[0]!)
        if (a.id == 'old') a.copyWith(songCount: 3) else a,
    ];
    await seed(index: Index.finished);
    server([...movedS1(), zlast]);
    listSaysThree();
    await run();
    await cancelledAt('zlast');
    server([...movedS1(), zlast], index: Index.finished);
    listSaysThree();
    await run();
    expect((await db.libraryDao.getAlbumById('old'))!.songCount, 3);
  });

  for (final path in ['a delta', 'opening the album']) {
    test('a full answer to $path ends the run of short ones', () async {
      await seed();
      server(cut(['s2', 's3']));
      await run();
      server(before());
      if (path == 'a delta') {
        await run(delta);
      } else {
        api.calls.clear();
        await engine.hydrateAlbum('old');
      }
      expect(asked('old'), 1);
      server(cut(['s2', 's3']));
      await run();
      await expectUntouched();
    });
  }

  test('more partly listed albums than can be remembered are not asked '
      'again', () async {
    final albums = [
      for (var i = 0; i < 2100; i++)
        album('a$i', [song('x$i', 'a$i'), song('y$i', 'a$i')]),
    ];
    server(albums, index: Index.finished);
    await run();
    final asks = <int>[];
    for (var i = 0; i < 3; i++) {
      server(albums, index: Index.finished);
      omit({for (var j = 0; j < 2100; j++) 'y$j'});
      await run();
      asks.add(albumAsks());
    }
    expect(asks, [2000, 0, 0]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('an index that omits songs and lists a gone one costs one '
      'request', () async {
    server(pairs(), index: Index.finished);
    await run();
    final asks = <int>[];
    for (var i = 0; i < 3; i++) {
      server(pairs(), index: Index.finished);
      omit({'x0', 'y0'});
      api.bulkSongPages[0] = [...api.bulkSongPages[0]!, song('gone', 'a0')];
      await run();
      asks.add(asked('a0'));
    }
    expect(asks, [1, 0, 0]);
    expect(await live('a0'), ['x0', 'y0']);
  });

  for (final error in <Exception>[
    TimeoutException('a0'),
    const SubsonicForbiddenException(message: 'denied'),
    const SubsonicNotFoundException(message: 'gone'),
  ]) {
    test('a partly listed album whose ask fails stays complete: '
        '$error', () async {
      server(pairs(), index: Index.finished);
      await run();
      server(pairs(), index: Index.finished);
      omit({'y0'});
      api.albumErrors['a0'] = error;
      await run();
      expect(asked('a0'), 1);
      expect(await complete('a0'), isTrue);
      expect(await live('a0'), ['x0', 'y0']);
      await run(delta);
      expect(asked('a0'), 0);
    });
  }

  test('a partly listed album with an empty answer stays complete', () async {
    server(pairs(), index: Index.finished);
    await run();
    server(pairs(), index: Index.finished);
    omit({'y0'});
    api.albumDetails['a0'] = album('a0', const [], count: 2);
    await run();
    expect(asked('a0'), 1);
    expect(await complete('a0'), isTrue);
    expect(await live('a0'), ['x0', 'y0']);
    await run(delta);
    expect(asked('a0'), 0);
  });

  test('an authentication error for a partly listed album stays '
      'fatal', () async {
    server(pairs(), index: Index.finished);
    await run();
    server(pairs(), index: Index.finished);
    omit({'y0'});
    api.albumErrors['a0'] = const SubsonicAuthException(message: 'denied');
    final state = await engine.executeSyncPlan(syncPlanForTest(snapshot));
    expect(state.status, LibrarySyncStatus.failed);
  });

  test('reusing a failed ask takes no song from another album', () async {
    server(pairs(), index: Index.finished);
    await run();
    // y0 moved to a1.
    server([
      pairs().first,
      album('a1', [song('x1', 'a1'), song('y1', 'a1'), song('y0', 'a1')]),
      ...pairs().skip(2),
    ], index: Index.finished);
    api.bulkSongPages[0] = [
      for (final s in api.bulkSongPages[0]!)
        if (s.id != 'y0' || s.albumId == 'a1') s,
    ];
    api.albumErrors['a0'] = TimeoutException('a0');
    await run();
    expect(await live('a1'), ['x1', 'y0', 'y1']);
  });

  test('a song only the probe page listed contradicts a short '
      'answer', () async {
    await seed(index: Index.finished);
    for (var i = 0; i < 2; i++) {
      server(cut(['s2', 's3']), index: Index.finished);
      api.bulkSongPages[0] = [song('s1', 'old')];
      api.failOffset = 0;
      await run(repair);
    }
    await expectUntouched();
  });

  test('a death after the commit leaves no older evidence', () async {
    await seed();
    server(movedS1());
    await run();
    server(before());
    await engine.executeSyncPlan(
      syncPlanForTest(snapshot),
      onProgress: (state) {
        if (state.stage == LibrarySyncStage.cleaningCandidate) {
          throw StateError('died');
        }
      },
    );
    server(movedS1());
    await run();
    await expectUntouched();
  });

  test('listed songs do not count towards a large removal', () async {
    Album big(int listed) => album('big', [
      for (var i = 0; i < listed; i++) song('b$i', 'big'),
    ], count: 510);
    server([big(510)], index: Index.finished);
    await run();
    // The index lists the other 508 without an album id.
    server([big(2)], index: Index.finished);
    api.bulkSongPages[0] = [
      ...api.bulkSongPages[0]!,
      for (var i = 2; i < 510; i++) Song(id: 'b$i', title: 'b$i'),
    ];
    // Not held for confirmation.
    expect((await run()).candidateStatus, isNull);
    expect(await live('big'), hasLength(510));
  });

  // Every way a run can end after it marked a believed album: the next run
  // must not take the mark over.
  for (final end in ['cancelled', 'failed in the promotion', 'deferred']) {
    test('a run $end after believing a short answer is not resumed', () async {
      await seed();
      server(movedS1());
      await run();
      if (end == 'failed in the promotion') {
        await db.customStatement(
          'CREATE TRIGGER die BEFORE INSERT ON entity_identity_aliases '
          "BEGIN SELECT RAISE(ABORT, 'died'); END",
        );
      }
      if (end == 'deferred') {
        // Idle when the pages are collected, scanning before the promotion.
        api.scanStatusQueue.addAll(const [
          ScanStatus(scanning: false),
          ScanStatus(scanning: true, count: 3),
        ]);
      }
      api.calls.clear();
      final ended = await engine.executeSyncPlan(
        syncPlanForTest(snapshot),
        onProgress: (state) {
          if (state.stage != LibrarySyncStage.validatingCandidate) return;
          if (end == 'cancelled') engine.cancelSync();
        },
      );
      expect(ended.catalogPublishedThisRun, isFalse);
      expect(asked('old'), 1);
      await expectUntouched();
      await db.customStatement('DROP TRIGGER IF EXISTS die');
      server(before());
      await run();
      expect(asked('old'), 1);
      await expectUntouched();
    });
  }

  test('a large removal survives a deferred confirmation, and the scan '
      'streak counts', () async {
    List<Album> big(int listed) => [
      album('big', [
        for (var i = 0; i < listed; i++) song('b$i', 'big'),
      ], count: 510),
    ];
    server(big(510));
    await run();
    server(big(2));
    await run();
    await engine.executeSyncPlan(syncPlanForTest(snapshot));
    for (var streak = 1; streak <= 2; streak++) {
      api.scanStatus = const ScanStatus(scanning: true, count: 3);
      final state = await engine.executeSyncPlan(
        await repairPlanAfterDialog(db),
      );
      expect(state.status, LibrarySyncStatus.deferred);
      expect(state.candidateStatus, 'awaitingDeletionConfirmation');
      final capabilities = await strings(
        'SELECT capabilities FROM server_config',
      );
      expect(
        capabilities.single,
        contains('"libraryScanDeferralStreak":"$streak"'),
      );
    }
    api.scanStatus = null;
    await engine.executeSyncPlan(await repairPlanAfterDialog(db));
    expect(await live('big'), ['b0', 'b1']);
  });
}
