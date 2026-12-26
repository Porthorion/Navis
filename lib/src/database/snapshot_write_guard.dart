import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/source_id.dart';

/// Read inside the write transaction, after the network response arrives.
/// Successful local edits remain protected even after their outbox is drained.
class SnapshotWriteGuard {
  new(this._stars, this._ratings, this._pending, this._servers);

  final Set<String> _stars;
  final Set<String> _ratings;
  final Map<String, DateTime?> _pending;

  /// Server profile ids by `id_key`.
  final Map<String, int> _servers;

  static Future<SnapshotWriteGuard> read(
    NavisDatabase db,
    DateTime? since,
  ) async {
    final mutations = since == null
        ? <LibrarySyncLocalMutationsTableData>[]
        : await (db.select(
            db.librarySyncLocalMutationsTable,
          )..where((row) => row.createdAt.isBiggerOrEqualValue(since))).get();
    final pending = await db.select(db.starSyncQueueTable).get();
    final server = db.serverConfigTable;
    final servers = await (db.selectOnly(
      server,
    )..addColumns([server.id, server.idKey])).get();
    return SnapshotWriteGuard(
      {
        for (final row in mutations)
          if (row.operation == 'star') '${row.entityType}:${row.entityId}',
      },
      {
        for (final row in mutations)
          if (row.operation == 'rating') '${row.entityType}:${row.entityId}',
        for (final row in pending)
          if (row.operation == 'rating') '${row.itemType}:${row.itemId}',
      },
      {
        for (final row in pending)
          if (row.operation == 'star')
            '${row.itemType}:${row.itemId}': row.action == 'star'
                ? row.queuedAt
                : null,
      },
      {
        for (final row in servers)
          row.read(server.idKey)!: row.read(server.id)!,
      },
    );
  }

  /// The owner of the library row or server playlist [id]. Absent, never a
  /// null value, when no profile matches: a write must not clear an owner.
  Value<int?> serverIdOf(String id) {
    final server = _servers[parseSourceId(id, _servers.keys.toSet()).idKey];
    return server == null ? const Value.absent() : Value(server);
  }

  Value<DateTime?> _star(String type, String id, Value<DateTime?> incoming) {
    final key = '$type:$id';
    if (_stars.contains(key)) return const Value.absent();
    if (_pending.containsKey(key)) return Value(_pending[key]);
    return _known(incoming);
  }

  /// A field an answer leaves out says nothing (#1487): the starred list
  /// removes likes, and a removed rating arrives as 0.
  static Value<T?> _known<T>(Value<T?> incoming) =>
      incoming.present && incoming.value == null
      ? const Value.absent()
      : incoming;

  ArtistsTableCompanion artist(ArtistsTableCompanion row) => row.copyWith(
    serverId: serverIdOf(row.id.value),
    starred: _star('artist', row.id.value, row.starred),
  );

  AlbumsTableCompanion album(AlbumsTableCompanion row) => row.copyWith(
    serverId: serverIdOf(row.id.value),
    starred: _star('album', row.id.value, row.starred),
    userRating: _ratings.contains('album:${row.id.value}')
        ? const Value.absent()
        : _known(row.userRating),
  );

  SongsTableCompanion song(SongsTableCompanion row) => row.copyWith(
    serverId: serverIdOf(row.id.value),
    starred: _star('song', row.id.value, row.starred),
    userRating: _ratings.contains('song:${row.id.value}')
        ? const Value.absent()
        : _known(row.userRating),
  );
}
