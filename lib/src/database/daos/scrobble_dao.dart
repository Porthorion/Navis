import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/scrobble_queue_table.dart';

part 'scrobble_dao.g.dart';

@DriftAccessor(tables: [ScrobbleQueueTable])
class ScrobbleDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$ScrobbleDaoMixin {
  new(super.attachedDatabase);

  Future<void> enqueue({
    required String songId,
    required String provider,
    required bool submission,
    required String sessionKey,
    String? trackTitle,
    String? artistName,
    String? albumName,
    int? durationSeconds,
    required DateTime createdAt,
    required DateTime nextAttemptAt,
    required DateTime expiresAt,
  }) {
    return into(scrobbleQueueTable).insert(
      ScrobbleQueueTableCompanion.insert(
        songId: songId,
        provider: Value(provider),
        submission: submission,
        sessionKey: sessionKey,
        trackTitle: Value(trackTitle),
        artistName: Value(artistName),
        albumName: Value(albumName),
        durationSeconds: Value(durationSeconds),
        createdAt: createdAt,
        nextAttemptAt: nextAttemptAt,
        expiresAt: expiresAt,
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<List<ScrobbleQueueTableData>> getDueEntries(
    DateTime now, {
    int limit = 50,
    bool submissionsOnly = false,
  }) {
    final query = select(scrobbleQueueTable)
      ..where(
        (table) =>
            table.nextAttemptAt.isSmallerOrEqualValue(now) &
            table.expiresAt.isBiggerThanValue(now) &
            (submissionsOnly
                ? table.submission.equals(true)
                : const Constant(true)),
      )
      ..orderBy([(table) => OrderingTerm.asc(table.nextAttemptAt)])
      ..limit(limit);
    return query.get();
  }

  /// Atomically takes a due row for delivery by pushing its `nextAttemptAt`
  /// to [until]. Returns false when another flusher (this or the background
  /// engine) already claimed it or it is no longer due. A claimer that
  /// crashes leaves the row due again once [until] passes.
  Future<bool> tryClaim(int id, DateTime now, DateTime until) async {
    final claimed =
        await (update(scrobbleQueueTable)..where(
              (table) =>
                  table.id.equals(id) &
                  table.nextAttemptAt.isSmallerOrEqualValue(now),
            ))
            .write(ScrobbleQueueTableCompanion(nextAttemptAt: Value(until)));
    return claimed == 1;
  }

  Future<void> markDelivered(int id) {
    return (delete(
      scrobbleQueueTable,
    )..where((table) => table.id.equals(id))).go();
  }

  Future<void> reschedule({
    required int id,
    required int attempts,
    required DateTime nextAttemptAt,
    String? lastError,
  }) {
    return (update(
      scrobbleQueueTable,
    )..where((table) => table.id.equals(id))).write(
      ScrobbleQueueTableCompanion(
        attempts: Value(attempts),
        nextAttemptAt: Value(nextAttemptAt),
        lastError: Value(lastError),
      ),
    );
  }

  Future<void> pruneExpired(DateTime now) {
    return (delete(
      scrobbleQueueTable,
    )..where((table) => table.expiresAt.isSmallerOrEqualValue(now))).go();
  }

  Future<void> clearAll() => delete(scrobbleQueueTable).go();

  Future<int> countEntries() async {
    final countExpression = scrobbleQueueTable.id.count();
    final query = selectOnly(scrobbleQueueTable)
      ..addColumns(<Expression<Object>>[countExpression]);
    final row = await query.getSingle();
    final resolvedCount = row.read(countExpression) ?? 0;
    return resolvedCount;
  }
}
