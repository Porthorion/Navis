import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart'
    show SyncCancelledException;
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

  Future<void> snapshot() => serialDriftEngine(
    api: api,
    database: database,
    repository: repository,
  ).executeSyncPlan(syncPlanForTest(LibrarySyncPlanKind.catalogSnapshot));

  Future<void> expectUnfinished() async => expect(
    (await database.select(database.librarySyncStateTable).getSingle())
        .candidateStatus,
    'collecting',
  );

  /// A sync the app did not live to finish.
  Future<void> cutOff(Future<void> Function() run, String atAlbum) async {
    api.albumErrors
      ..clear()
      ..[atAlbum] = const SyncCancelledException();
    await run();
    api.albumErrors.clear();
    await expectUnfinished();
  }

  /// Lists on the server, and an index that stops after [indexed] songs.
  Future<void> serveListsAfterUpdate(int indexed) async {
    api.bulkSongPages[0] = songs(null);
    await repair();
    api.bulkSongPages[0] = songs().sublist(0, indexed);
    api.fastPathPages[0] = [
      ...api.fastPathPages[0]!,
      const Album(id: 'album-10', name: 'Album 10', songCount: 1),
    ];
    api.albumDetails['album-10'] = const Album(id: 'album-10', name: 'New');
  }

  Future<void> expectAllLists() async {
    for (final song in songs()) {
      expect(await stored(song.id), [_one, _guest], reason: song.id);
    }
  }

  test('a repair asks again for albums a cut-off sync reused', () async {
    await serveListsAfterUpdate(8);
    await cutOff(snapshot, 'album-10');
    api.calls.clear();

    await repair();

    expect(detailCalls(), contains('getAlbum:album-9'));
    await expectAllLists();
  }, skip: !sqliteAvailable);

  int asked(int album) =>
      detailCalls().where((c) => c == 'getAlbum:album-$album').length;

  // Answers are written four at a time here, so each cut-off run keeps some.
  test('a repair cut off again and again still ends', () async {
    await serveListsAfterUpdate(1);
    await cutOff(snapshot, 'album-10');

    api.calls.clear();
    await cutOff(repair, 'album-7');
    await cutOff(repair, 'album-9');
    await repair();

    await expectAllLists();
    expect([asked(2), asked(3), asked(4)], [1, 1, 1]);
  }, skip: !sqliteAvailable);

  test('one album that always fails does not restart the repair', () async {
    await serveListsAfterUpdate(1);
    api.albumErrors['album-6'] = const SubsonicConnectionException('down');
    api.albumErrors['album-9'] = const SyncCancelledException();
    await repair();
    await expectUnfinished();
    api.albumErrors.remove('album-9');
    api.calls.clear();

    await repair();

    expect([asked(2), asked(3)], [0, 0]);
    expect(await stored('song-9'), [_one, _guest]);
  }, skip: !sqliteAvailable);

  test('a server without lists costs later syncs no requests', () async {
    api.bulkSongPages[0] = songs(null);
    await repair();
    api.bulkSongPages[0] = songs(null).sublist(0, 8);
    api.albumDetails['album-9'] = Album(
      id: 'album-9',
      name: 'Album',
      songs: [songs(null).last],
    );
    await repair();
    api.calls.clear();

    await snapshot();
    await snapshot();

    expect(detailCalls(), isEmpty);
  }, skip: !sqliteAvailable);

  /// What 1.5.5 leaves as the candidate's scan token: the bare scan, or none.
  Future<void> writeCandidateTokenAsOldBuild(String? token) async {
    final server = (await repository.getActiveServer())!;
    final capabilities =
        jsonDecode(server.capabilitiesJson ?? '{}') as Map<String, dynamic>;
    final navis = capabilities.putIfAbsent(
      'navis',
      () => <String, dynamic>{},
    ) as Map<String, dynamic>;
    navis.remove('libraryCandidateScanToken');
    if (token != null) navis['libraryCandidateScanToken'] = token;
    await (database.update(
      database.serverConfigTable,
    )..where((t) => t.id.equals(server.id!))).write(
      ServerConfigTableCompanion(capabilities: Value(jsonEncode(capabilities))),
    );
  }

  final lastScan = DateTime.utc(2026, 1, 2);

  for (final scan in [null, lastScan]) {
    test('a snapshot staged by 1.5.5 is collected again '
        '(scan ${scan == null ? 'unnamed' : 'named'})', () async {
      if (scan != null) {
        api.scanStatus = ScanStatus(scanning: false, lastScan: scan);
      }
      api.bulkSongPages[0] = songs();
      await repair();
      // 1.5.5 drops the lists it does not know, and is cut off.
      api.bulkSongPages[0] = songs(null).sublist(0, 8);
      api.albumDetails['album-9'] = Album(
        id: 'album-9',
        name: 'Album',
        songs: [songs(null).last],
      );
      await cutOff(repair, 'album-9');
      await writeCandidateTokenAsOldBuild(scan?.toIso8601String());
      api.bulkSongPages[0] = songs();

      await repair();

      await expectAllLists();
    }, skip: !sqliteAvailable);
  }

  test('a resumed repair records the bare scan token', () async {
    Future<String?> reconciled() async =>
        (await database
                .select(database.libraryScanObservationTable)
                .getSingle())
            .reconciledToken;
    api.scanStatus = ScanStatus(scanning: false, lastScan: lastScan);
    await serveListsAfterUpdate(8);
    final newer = lastScan.add(const Duration(days: 1));
    api.scanStatus = ScanStatus(scanning: false, lastScan: newer);
    await cutOff(repair, 'album-10');
    expect(await reconciled(), lastScan.toIso8601String());
    // With no status to read, promotion waits until the deferral cap releases
    // it, and then reconciles the scan the snapshot was collected under.
    api.onGetScanStatus = () async =>
        throw const SubsonicConnectionException('down');

    Future<String?> candidate() async =>
        (await database.select(database.librarySyncStateTable).getSingle())
            .candidateStatus;
    for (var run = 0; run < 10 && await candidate() != null; run++) {
      await repair();
    }

    expect(await candidate(), isNull);
    expect(await reconciled(), newer.toIso8601String());
  }, skip: !sqliteAvailable);

  test('a search result writes the list and never clears it', () async {
    await persistProvisionalSearchSongs(database.libraryDao, songs());
    expect(await stored('song-1'), [_one, _guest]);

    await persistProvisionalSearchSongs(database.libraryDao, songs(null));
    expect(await stored('song-1'), [_one, _guest]);
  }, skip: !sqliteAvailable);
}
