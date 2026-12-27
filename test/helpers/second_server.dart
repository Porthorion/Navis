import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';

/// The `id_key` of the second server: its row ids end in `~bbbbbbbb`.
const secondKey = 'bbbbbbbb';

/// Metadata B's `b-twin` shares with a song the first server can serve.
const twinTitle = 'Twin';
const twinArtist = 'Twin Artist';
const twinDuration = 200;
const twinRecording = 'mb-twin';

/// A second server's rows, as they were when seeded.
class SecondServer {
  new _(this.id, this._seeded);

  final int id;
  final Map<String, List<String>> _seeded;
}

/// An id of the second server.
String b(String name) => '$name~$secondKey';

/// Adds server B (user `bob`) after the saved one, so A stays active, with
/// rows that a sync of A must leave alone.
Future<SecondServer> seedSecondServer(NavisDatabase db) async {
  final server = await db
      .into(db.serverConfigTable)
      .insert(
        ServerConfigTableCompanion.insert(
          url: 'https://second.example.com',
          username: 'bob',
          apiVersion: '1.16.1',
          idKey: const Value(secondKey),
        ),
      );
  final owner = Value(server);
  final when = DateTime.utc(2026, 1, 2);

  Future<void> album(
    String name, {
    bool provisional = false,
    bool hydrated = true,
    String? availability,
    int? rank,
    DateTime? starred,
    bool synced = true,
  }) => db
      .into(db.albumsTable)
      .insert(
        AlbumsTableCompanion.insert(
          serverId: owner,
          id: b(name),
          name: name,
          artistId: Value(b('b-artist')),
          songsHydrated: Value(hydrated),
          isProvisional: Value(provisional),
          catalogAvailability: Value(availability),
          recentlyAddedRank: Value(rank),
          starred: Value(starred),
          // A sync of B has stamped its albums, all but one from before the
          // stamp.
          syncedAt: Value(synced ? when : null),
          // Long due for song verification; a fixed time also shows a sync of A
          // that re-stamps it.
          songsVerifiedAt: Value(DateTime.utc(2000)),
          // Newer than anything the first server serves.
          serverCreatedAt: Value(DateTime.utc(2030)),
        ),
      );

  Future<void> song(
    String name, {
    String? title,
    String? artistName,
    String? recording,
    DateTime? starred,
    bool gone = false,
    bool copy = false,
  }) => db
      .into(db.songsTable)
      .insert(
        SongsTableCompanion.insert(
          serverId: owner,
          id: b(name),
          title: title ?? name,
          albumId: Value(b('b-album')),
          artistId: Value(b('b-artist')),
          artistName: Value(artistName),
          duration: const Value(twinDuration),
          recordingMbid: Value(recording),
          starred: Value(starred),
          isProvisional: Value(copy),
          isExternal: Value(copy),
          serverDeletedAt: Value(gone ? when : null),
          catalogAvailability: Value(gone ? 'confirmedMissing' : null),
        ),
      );

  await db
      .into(db.artistsTable)
      .insert(
        ArtistsTableCompanion.insert(
          serverId: owner,
          id: b('b-artist'),
          name: 'B Artist',
        ),
      );
  await album('b-album', rank: 0);
  await album('b-rebuild', availability: 'pendingRebuild', synced: false);
  await song('b-liked', starred: when);
  await song(
    'b-twin',
    title: twinTitle,
    artistName: twinArtist,
    recording: twinRecording,
    // A like with nothing waiting to be sent: only the scope keeps it.
    starred: when,
  );
  await song('b-hidden', starred: when, gone: true);
  await db
      .into(db.playlistsTable)
      .insert(
        PlaylistsTableCompanion.insert(
          serverId: owner,
          id: b('b-playlist'),
          name: 'B Mix',
          owner: const Value('bob'),
        ),
      );
  await db
      .into(db.playlistSongsTable)
      .insert(
        PlaylistSongsTableCompanion.insert(
          playlistId: b('b-playlist'),
          songId: b('b-twin'),
          sortOrder: 0,
        ),
      );
  await db.starSyncDao.queueStarAction(
    itemId: b('b-liked'),
    itemType: 'song',
    action: 'star',
  );
  // A remote copy of the same recording, liked and downloaded: identity
  // matching of A must not take it for its own.
  await song(
    'b-copy',
    title: twinTitle,
    artistName: twinArtist,
    recording: twinRecording,
    starred: when,
    copy: true,
  );
  for (final name in ['b-liked', 'b-copy']) {
    await db.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: b(name),
        filePath: '/nowhere/$name.mp3',
        fileSize: 3,
        format: 'mp3',
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
        lastAccessedAt: when,
      ),
    );
  }
  await db
      .into(db.artistsTable)
      .insert(
        ArtistsTableCompanion.insert(
          serverId: owner,
          id: b('b-old-artist'),
          name: 'B Old Artist',
          isProvisional: const Value(true),
          starred: Value(when),
        ),
      );
  await album('b-waiting', hydrated: false);
  await album('b-provisional', provisional: true, starred: when);
  // A liked album whose song moved on: evidence the global prune keeps.
  await album('b-moved', starred: when);
  await db.customStatement(
    'INSERT INTO parent_moves '
    '(parent_type, old_id, song_id, target_id, settled) '
    "VALUES ('album', ?, ?, ?, 0)",
    [b('b-moved'), b('b-liked'), b('b-album')],
  );
  return SecondServer._(server, await _rowsOf(db, server));
}

/// Every row of every table that belongs to B: by its owner, or by an id of
/// B's in any column. So a row written *about* B under A's owner counts too.
Future<Map<String, List<String>>> _rowsOf(NavisDatabase db, int server) async {
  final tables = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
      .map((row) => row.read<String>('name'))
      .get();
  final rows = <String, List<String>>{};
  for (final table in tables) {
    final own = [
      for (final row in await db.customSelect('SELECT * FROM "$table"').get())
        if (row.data['server_id'] == server ||
            row.data.values.any(
              (value) => value is String && value.endsWith('~$secondKey'),
            ))
          '${row.data}',
    ]..sort();
    if (own.isNotEmpty) rows[table] = own;
  }
  return rows;
}

Future<void> expectSecondServerUntouched(
  NavisDatabase db,
  SecondServer second,
) async {
  final now = await _rowsOf(db, second.id);
  for (final table in {...second._seeded.keys, ...now.keys}) {
    expect(
      now[table] ?? const <String>[],
      second._seeded[table] ?? const <String>[],
      reason: "server B's rows in $table",
    );
  }
}
