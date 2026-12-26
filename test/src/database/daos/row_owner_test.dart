import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  late NavisDatabase db;

  setUp(() {
    db = createTestDatabase();
    addTearDown(db.close);
  });

  // Not id 1, so a literal cannot pass.
  Future<void> addServer() => db.customStatement(
    'INSERT INTO server_config (id, url, username, api_version) '
    "VALUES (7, 'https://h.example', 'u', '1.16.1')",
  );

  Future<int?> owner(String table, String id) async =>
      (await db
              .customSelect(
                'SELECT server_id FROM $table WHERE id = ?',
                variables: [Variable<String>(id)],
              )
              .getSingle())
          .read<int?>('server_id');

  ArtistsTableCompanion artist(String id) =>
      ArtistsTableCompanion.insert(id: id, name: 'n');
  AlbumsTableCompanion album(String id) =>
      AlbumsTableCompanion.insert(id: id, name: 'n');
  SongsTableCompanion song(String id, [String? albumId]) =>
      SongsTableCompanion.insert(id: id, title: 't', albumId: Value(albumId));
  PlaylistsTableCompanion playlist(String id) =>
      PlaylistsTableCompanion.insert(id: id, name: 'n');

  /// Every way a row gets into one of the four tables. Numbered as in the
  /// step 1 plan.
  final writers = <String, (String, String, Future<void> Function())>{
    '1 upsertArtists': (
      'artists',
      'x',
      () => db.libraryDao.upsertArtists([artist('x')]),
    ),
    '2 upsertProvisionalArtists': (
      'artists',
      'x',
      () => db.libraryDao.upsertProvisionalArtists([artist('x')]),
    ),
    '3 upsertAlbums': (
      'albums',
      'x',
      () => db.libraryDao.upsertAlbums([album('x')]),
    ),
    '4 upsertProvisionalAlbums': (
      'albums',
      'x',
      () => db.libraryDao.upsertProvisionalAlbums([album('x')]),
    ),
    '5 reconcile albums': (
      'albums',
      'x',
      () => db.libraryDao.reconcileSongsForAlbumsChunk(
        {'x': const []},
        albumMetadata: [album('x')],
      ),
    ),
    '6 reconcile songs': (
      'songs',
      'x',
      () => db.libraryDao.reconcileSongsForAlbumsChunk(
        {
          'al': [song('x', 'al')],
        },
        albumMetadata: [album('al')],
      ),
    ),
    '7 upsertSongs': (
      'songs',
      'x',
      () => db.libraryDao.upsertSongs([song('x')]),
    ),
    '8 upsertProvisionalSongs': (
      'songs',
      'x',
      () => db.libraryDao.upsertProvisionalSongs([song('x')]),
    ),
    '9 registerUnmatchedDownload': (
      'songs',
      'x',
      () async {
        await db.libraryDao.registerUnmatchedDownload(
          identityHint: null,
          fallbackId: 'x',
          title: 't',
          filePath: '/downloads/x.mp3',
          fileSize: 1,
          format: 'mp3',
        );
      },
    ),
    '10 replaceArtists': (
      'artists',
      'x',
      () => db.libraryDao.replaceArtists([artist('x')]),
    ),
    '11 upsertPlaylists': (
      'playlists',
      'x',
      () => db.playlistDao.upsertPlaylists([playlist('x')]),
    ),
    '12 replaceHydratedPlaylist': (
      'playlists',
      'x',
      () => db.playlistDao.replaceHydratedPlaylist(
        playlist('x'),
        const [],
        const [],
      ),
    ),
  };

  for (final MapEntry(key: name, value: (table, id, write))
      in writers.entries) {
    test('$name stamps the server', () async {
      await addServer();

      await write();

      expect(await owner(table, id), 7);
    });

    test('$name without a server leaves no owner', () async {
      await write();

      expect(await owner(table, id), isNull);
    });
  }

  test('a row written again gets the owner it was missing', () async {
    Future<void> writeAll() async {
      await db.libraryDao.upsertArtists([artist('ar')]);
      await db.libraryDao.upsertAlbums([album('al')]);
      await db.libraryDao.upsertSongs([song('s')]);
      await db.playlistDao.upsertPlaylists([playlist('pl')]);
    }

    await writeAll();
    await addServer();
    await writeAll();

    for (final (table, id) in [
      ('artists', 'ar'),
      ('albums', 'al'),
      ('songs', 's'),
      ('playlists', 'pl'),
    ]) {
      expect(await owner(table, id), 7, reason: table);
    }
  });

  test('a write that finds no server never clears an owner', () async {
    await addServer();
    await db.libraryDao.upsertSongs([song('s')]);
    await db.customStatement("UPDATE server_config SET id_key = 'bbbbbbbb'");

    // No unkeyed profile now: a bare id has no server to name.
    await db.libraryDao.upsertSongs([
      song('s').copyWith(serverId: const Value(null)),
    ]);

    expect(await owner('songs', 's'), 7);
  });

  test(
    'a suffixed id belongs to its profile, an unknown one does not',
    () async {
      await addServer();
      await db.customStatement(
        'INSERT INTO server_config (id, url, username, api_version, id_key) '
        "VALUES (9, 'https://o.example', 'u', '1.16.1', 'bbbbbbbb')",
      );

      await db.libraryDao.upsertSongs([song('s~bbbbbbbb'), song('s~cccccccc')]);

      expect(await owner('songs', 's~bbbbbbbb'), 9);
      expect(await owner('songs', 's~cccccccc'), 7);
    },
  );

  test('a device playlist never gets an owner', () async {
    await addServer();

    final id = await db.playlistDao.createLocalPlaylist('n', const []);
    await db.playlistDao.upsertPlaylists([
      playlist('local:2').copyWith(isLocal: const Value(true)),
    ]);

    expect(await owner('playlists', id), isNull);
    expect(await owner('playlists', 'local:2'), isNull);
  });
}
