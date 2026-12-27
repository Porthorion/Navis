import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/server_config_table.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/utils/app_logger.dart';

part 'server_dao.g.dart';

@DriftAccessor(tables: [ServerConfigTable])
class ServerDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$ServerDaoMixin {
  new(super.attachedDatabase);

  /// Server id to `id_key`, in memory so that a client can read keys at each
  /// use. Filled before a config leaves the repository.
  final Map<int, String> _idKeys = {};

  bool _idKeysLoaded = false;

  /// Reads the keys of all profiles, removed ones too, until one read has
  /// succeeded. Later profiles arrive through [saveServer], which adds them,
  /// and a key is never changed or reused. So a config event of a running
  /// session has no read that could fail and end it.
  ///
  /// It adds and never replaces: a read that started before an insert must not
  /// drop the new key.
  Future<void> loadIdKeys() async {
    if (_idKeysLoaded) return;
    final rows = await select(serverConfigTable).get();
    _idKeys.addAll({for (final row in rows) row.id: row.idKey});
    _idKeysLoaded = true;
  }

  /// Empty for the first profile, and for an id no load has seen. Every stored
  /// config is loaded, so only a test that overrides the config gets there.
  String idKeyOf(int? id) => _idKeys[id] ?? '';

  Set<String> get knownIdKeys => {
    ..._idKeys.values.where((key) => key.isNotEmpty),
  };

  // There is one profile today. The order makes every read pick the same row
  // once there are more.
  Stream<ServerConfigTableData?> watchActiveServer() {
    final query = select(serverConfigTable)
      ..where(
        (table) =>
            table.isAuthenticated.equals(true) & table.removedAt.isNull(),
      )
      ..orderBy([(table) => OrderingTerm(expression: table.id)])
      ..limit(1);
    return query.watchSingleOrNull();
  }

  Future<ServerConfigTableData?> getActiveServer() {
    final query = select(serverConfigTable)
      ..where(
        (table) =>
            table.isAuthenticated.equals(true) & table.removedAt.isNull(),
      )
      ..orderBy([(table) => OrderingTerm(expression: table.id)])
      ..limit(1);
    return query.getSingleOrNull();
  }

  Future<ServerConfigTableData?> getRetainedServer() {
    final query = select(serverConfigTable)
      ..where((table) => table.removedAt.isNull())
      ..orderBy([(table) => OrderingTerm(expression: table.id)])
      ..limit(1);
    return query.getSingleOrNull();
  }

  /// Adds the unkeyed profile. A row that exists is never replaced: deleting
  /// it would take its sync state, review entries and aliases with it.
  Future<void> saveServer(ServerConfigTableCompanion companion) async {
    var dropped = const <String, int>{};
    await transaction(() async {
      final unkeyed = select(serverConfigTable)
        ..where((table) => table.idKey.equals(''));
      if (await unkeyed.getSingleOrNull() != null) {
        throw StateError('A server profile already exists.');
      }
      final fingerprint = accountFingerprintFor(
        companion.url.value,
        companion.username.value,
      );
      final id = await into(serverConfigTable).insert(
        companion.copyWith(
          fingerprint: Value(await freeFingerprint(fingerprint, '')),
        ),
      );
      _idKeys[id] = companion.idKey.present ? companion.idKey.value : '';
      // Library rows without an owner become this server's. There was no
      // profile, so no like, rating or waiting work belongs to this account.
      // The likes go first: after the claim the rows look like its own.
      final annotations = await _dropOwnerlessAnnotations();
      await claimOwnerlessRows(id);
      dropped = {...annotations, ...await _dropWaitingWork()};
    });
    if (dropped.isNotEmpty) {
      AppLogger.info('Sign-in dropped work with no account: $dropped.');
    }
  }

  /// Takes the likes and ratings off the rows nobody owns, and says from how
  /// many: a later remap would queue them for the new account, whose first
  /// sync brings its own. Not part of [claimOwnerlessRows], which the upgrade
  /// runs on the rows of the server it has.
  Future<Map<String, int>> _dropOwnerlessAnnotations() async {
    final db = attachedDatabase;
    const none = Value<DateTime?>(null);
    const unrated = Value<int?>(null);
    final songs =
        await (db.update(db.songsTable)..where(
              (row) =>
                  row.serverId.isNull() &
                  (row.starred.isNotNull() | row.userRating.isNotNull()),
            ))
            .write(
              const SongsTableCompanion(starred: none, userRating: unrated),
            );
    final albums =
        await (db.update(db.albumsTable)..where(
              (row) =>
                  row.serverId.isNull() &
                  (row.starred.isNotNull() | row.userRating.isNotNull()),
            ))
            .write(
              const AlbumsTableCompanion(starred: none, userRating: unrated),
            );
    final artists =
        await (db.update(db.artistsTable)
              ..where((row) => row.serverId.isNull() & row.starred.isNotNull()))
            .write(const ArtistsTableCompanion(starred: none));
    return {
      if (songs > 0) 'song likes and ratings': songs,
      if (albums > 0) 'album likes and ratings': albums,
      if (artists > 0) 'artist likes': artists,
    };
  }

  /// Deletes all that waits to be sent to, or was read for, an earlier
  /// account, and says how many rows of which table went. `parent_moves`
  /// counts: relinking queues the old parent's like and rating.
  Future<Map<String, int>> _dropWaitingWork() async {
    final db = attachedDatabase;
    final dropped = <String, int>{};
    for (final table in <ResultSetImplementation<Table, Object?>>[
      db.starSyncQueueTable,
      db.scrobbleQueueTable,
      db.listenBrainzFeedbackQueueTable,
      db.librarySyncLocalMutationsTable,
      db.librarySyncWorkTable,
      db.librarySyncCandidateSongsTable,
      db.librarySyncCandidateAlbumsTable,
      db.librarySyncCandidateArtistsTable,
      db.downloadQueueTable,
      db.parentMoveTable,
    ]) {
      final rows = await table.count().getSingle();
      if (rows > 0) dropped[table.aliasedName] = rows;
    }
    // The clear methods sign-out uses.
    await db.starSyncDao.clearAll();
    await db.scrobbleDao.clearAll();
    await db.listenBrainzFeedbackDao.clearAll();
    await db.librarySyncDao.clearLocalMutations();
    await db.librarySyncDao.discardAllPendingSessionWork();
    await db.librarySyncCandidateDao.clearAll();
    await db.downloadQueueDao.clearQueue();
    await db.songIdentityDao.clearParentMoves();
    return dropped;
  }

  /// Gives every library row and server playlist that has no owner to
  /// [serverId]. A device playlist has none.
  Future<void> claimOwnerlessRows(int serverId) async {
    final db = attachedDatabase;
    final owner = Value<int?>(serverId);
    await (db.update(db.songsTable)..where((row) => row.serverId.isNull()))
        .write(SongsTableCompanion(serverId: owner));
    await (db.update(db.albumsTable)..where((row) => row.serverId.isNull()))
        .write(AlbumsTableCompanion(serverId: owner));
    await (db.update(db.artistsTable)..where((row) => row.serverId.isNull()))
        .write(ArtistsTableCompanion(serverId: owner));
    await (db.update(db.playlistsTable)
          ..where((row) => row.serverId.isNull() & row.isLocal.equals(false)))
        .write(PlaylistsTableCompanion(serverId: owner));
  }

  /// [fingerprint] if no row has it, else a value of the row's own, else null:
  /// the unique index must never make a write fail. Plain SQL, because the
  /// migration to schema 143 runs this too.
  Future<String?> freeFingerprint(String fingerprint, String idKey) async {
    for (final value in [
      fingerprint,
      sha256.convert(utf8.encode('$fingerprint|$idKey')).toString(),
    ]) {
      final taken = await customSelect(
        'SELECT 1 FROM server_config WHERE fingerprint = ?',
        variables: [Variable<String>(value)],
      ).get();
      if (taken.isEmpty) return value;
    }
    return null;
  }

  /// Returns how many rows it changed: 0 when the profile is gone.
  Future<int> updateRetainedServer(
    int id,
    ServerConfigTableCompanion companion,
  ) {
    return (update(
      serverConfigTable,
    )..where((table) => table.id.equals(id))).write(companion);
  }

  Future<void> markSignedOut(int id) {
    return updateRetainedServer(
      id,
      const ServerConfigTableCompanion(isAuthenticated: Value(false)),
    );
  }

  Future<void> updateLastSynced(int id, DateTime value) {
    return updateRetainedServer(
      id,
      ServerConfigTableCompanion(lastSynced: Value(value)),
    );
  }

  Future<void> updateSyncTimestamps(
    int id, {
    required DateTime lastSynced,
    DateTime? lastFullSynced,
  }) {
    final companion = ServerConfigTableCompanion(
      lastSynced: Value(lastSynced),
      lastFullSynced: lastFullSynced == null
          ? const Value.absent()
          : Value(lastFullSynced),
    );
    return updateRetainedServer(id, companion);
  }

  Future<void> updateCapabilities(int id, String? value) {
    return updateRetainedServer(
      id,
      ServerConfigTableCompanion(capabilities: Value(value)),
    );
  }

  /// Notes that a search on this server returned a remote-catalogue item.
  Future<void> markRemoteCatalogueSeen(int id) {
    return (update(serverConfigTable)..where(
          (table) =>
              table.id.equals(id) & table.remoteCatalogueSeen.equals(false),
        ))
        .write(
          const ServerConfigTableCompanion(remoteCatalogueSeen: Value(true)),
        );
  }

  // This and [clearServer] take no id: they belong to the full wipe, which
  // empties every table.
  Future<void> clearSyncTimestamps() {
    return update(serverConfigTable).write(
      const ServerConfigTableCompanion(
        lastSynced: Value(null),
        lastFullSynced: Value(null),
      ),
    );
  }

  /// [emptyLibrary] is for after a wipe: library rows written since would
  /// make RESTRICT keep the server row, so they go in the same transaction.
  Future<void> clearServer({bool emptyLibrary = false}) {
    final db = attachedDatabase;
    return transaction(() async {
      if (emptyLibrary) {
        await db.delete(db.songGenreIndexTable).go();
        await db.delete(db.songsTable).go();
        await db.delete(db.albumsTable).go();
        await db.delete(db.artistsTable).go();
        await db.delete(db.playlistsTable).go();
      }
      await delete(serverConfigTable).go();
    });
  }
}
