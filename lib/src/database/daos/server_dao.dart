import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/server_config_table.dart';

part 'server_dao.g.dart';

@DriftAccessor(tables: [ServerConfigTable])
class ServerDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$ServerDaoMixin {
  new(super.attachedDatabase);

  // There is one profile today. The order makes every read pick the same row
  // once there are more.
  Stream<ServerConfigTableData?> watchActiveServer() {
    final query = select(serverConfigTable)
      ..where((table) => table.isAuthenticated.equals(true))
      ..orderBy([(table) => OrderingTerm(expression: table.id)])
      ..limit(1);
    return query.watchSingleOrNull();
  }

  Future<ServerConfigTableData?> getActiveServer() {
    final query = select(serverConfigTable)
      ..where((table) => table.isAuthenticated.equals(true))
      ..orderBy([(table) => OrderingTerm(expression: table.id)])
      ..limit(1);
    return query.getSingleOrNull();
  }

  Future<ServerConfigTableData?> getRetainedServer() {
    final query = select(serverConfigTable)
      ..orderBy([(table) => OrderingTerm(expression: table.id)])
      ..limit(1);
    return query.getSingleOrNull();
  }

  /// Adds the first profile. A row that exists is never replaced: deleting it
  /// would take its sync state, review entries and aliases with it.
  Future<void> saveServer(ServerConfigTableCompanion companion) async {
    await transaction(() async {
      if (await getRetainedServer() != null) {
        throw StateError('A server profile already exists.');
      }
      await into(serverConfigTable).insert(companion);
    });
  }

  Future<void> updateRetainedServer(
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

  Future<void> clearServer() => delete(serverConfigTable).go();
}
