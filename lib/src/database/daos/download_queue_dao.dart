import 'package:drift/drift.dart';
import 'package:navis/src/database/database_utils.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/download_queue_table.dart';
import 'package:navis/src/database/tables/schema_enums.dart';

part 'download_queue_dao.g.dart';

/// Queue priority of a quality change: the song's download stays until the new
/// file is registered, and only then is the old file deleted.
const int replacesDownloadPriority = 1;

@DriftAccessor(tables: [DownloadQueueTable])
class DownloadQueueDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$DownloadQueueDaoMixin {
  new(super.attachedDatabase);

  Stream<List<DownloadQueueTableData>> watchQueue() {
    final query = select(downloadQueueTable)
      ..orderBy([
        // The priorities of quality changes differ, but none goes first.
        (table) => OrderingTerm.desc(table.priority.isBiggerThanValue(0)),
        (table) => OrderingTerm.asc(table.addedAt),
      ]);
    return query.watch();
  }

  Future<int> enqueue(DownloadQueueTableCompanion companion) {
    return into(downloadQueueTable).insert(companion);
  }

  Future<void> updateProgress(int id, double progress) {
    return (update(downloadQueueTable)..where((table) => table.id.equals(id)))
        .write(DownloadQueueTableCompanion(progress: Value(progress)));
  }

  /// Returns how many rows changed: none when [id] has left the queue.
  Future<int> updateStatus(int id, DownloadStatus status) {
    return (update(
      downloadQueueTable,
    )..where((table) => table.id.equals(id))).write(
      DownloadQueueTableCompanion(
        status: Value(status),
        failureReason: status == DownloadStatus.downloading
            ? const Value(null)
            : const Value.absent(),
        failureDetail: status == DownloadStatus.downloading
            ? const Value(null)
            : const Value.absent(),
      ),
    );
  }

  /// Lowers every priority above [max] to it.
  Future<void> capPriority(int max) =>
      (update(downloadQueueTable)
            ..where((t) => t.priority.isBiggerThanValue(max)))
          .write(DownloadQueueTableCompanion(priority: Value(max)));

  Future<void> remove(int id) {
    return (delete(
      downloadQueueTable,
    )..where((table) => table.id.equals(id))).go();
  }

  Future<void> clearQueue() {
    return delete(downloadQueueTable).go();
  }

  /// Removes the row only while it is still [songId]'s: a join may move it.
  Future<void> removeForSong(int id, String songId) => (delete(
    downloadQueueTable,
  )..where((t) => t.id.equals(id) & t.songId.equals(songId))).go();

  /// The row as it is now: a join moves it to another song under a worker.
  Future<DownloadQueueTableData?> findById(int id) => (select(
    downloadQueueTable,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Look up a queue item by [songId]. Returns `null` if not found.
  Future<DownloadQueueTableData?> findBySongId(String songId) {
    final query = select(downloadQueueTable)
      ..where((t) => t.songId.equals(songId))
      ..limit(1);
    return query.getSingleOrNull();
  }

  /// Return only items with status [DownloadStatus.queued], quality changes
  /// first, then by addedAt.  Used by the download service to pick the next item.
  Future<List<DownloadQueueTableData>> getQueuedItems() {
    final query = select(downloadQueueTable)
      ..where((t) => t.status.equalsValue(DownloadStatus.queued))
      ..orderBy([
        (t) => OrderingTerm.desc(t.priority.isBiggerThanValue(0)),
        (t) => OrderingTerm.asc(t.addedAt),
      ]);
    return query.get();
  }

  /// Reset any items stuck in `downloading` back to `queued`.
  ///
  /// Call on startup to recover from a previous app kill.
  /// Returns how many downloads were interrupted.
  ///
  /// With [keepJournaled], rows that carry a finish journal past the transfer
  /// stay as they are, for a launch whose journal paths cannot be trusted; an
  /// interrupted transfer holds nothing and is requeued as usual. Rows in
  /// [except] belong to a live worker and are left alone.
  Future<int> requeueStuckDownloads({
    bool keepJournaled = false,
    Iterable<int> except = const <int>[],
  }) {
    return (update(downloadQueueTable)..where(
          (t) =>
              t.status.equalsValue(DownloadStatus.downloading) &
              t.id.isNotIn(except) &
              (keepJournaled
                  ? t.finishJournal.isNull() |
                        t.finishJournal.like('%"phase":"transferring"%')
                  : const Constant(true)),
        ))
        .write(
          const DownloadQueueTableCompanion(
            status: Value(DownloadStatus.queued),
            progress: Value(0),
          ),
        );
  }

  /// Reset all failed items to `queued` so they can be retried.
  Future<void> retryAllFailed() {
    return (update(
      downloadQueueTable,
    )..where((t) => t.status.equalsValue(DownloadStatus.failed))).write(
      const DownloadQueueTableCompanion(
        status: Value(DownloadStatus.queued),
        progress: Value(0),
        retryCount: Value(0),
        failureReason: Value(null),
        failureDetail: Value(null),
        finishJournal: Value(null),
      ),
    );
  }

  Future<void> retry(int id) =>
      (update(downloadQueueTable)..where((t) => t.id.equals(id))).write(
        const DownloadQueueTableCompanion(
          status: Value(DownloadStatus.queued),
          progress: Value(0),
          retryCount: Value(0),
          failureReason: Value(null),
          failureDetail: Value(null),
          finishJournal: Value(null),
        ),
      );

  Future<void> recordFailure(
    int id,
    DownloadFailureReason reason, {
    String? detail,
    DownloadStatus status = DownloadStatus.failed,
  }) => (update(downloadQueueTable)..where((t) => t.id.equals(id))).write(
    DownloadQueueTableCompanion(
      status: Value(status),
      progress: const Value(0),
      failureReason: Value(reason),
      failureDetail: Value(detail),
    ),
  );

  Future<void> writeFinishJournal(int id, String? journal) =>
      (update(downloadQueueTable)..where((t) => t.id.equals(id))).write(
        DownloadQueueTableCompanion(finishJournal: Value(journal)),
      );

  /// Return the set of songIds that are currently queued or downloading.
  Future<Set<String>> getActiveSongIds() async {
    final query = selectOnly(downloadQueueTable)
      ..where(
        downloadQueueTable.status.isIn([
          DownloadStatus.queued.name,
          DownloadStatus.downloading.name,
        ]),
      )
      ..addColumns([downloadQueueTable.songId]);
    final rows = await query.get();
    return rows
        .map((r) => r.read(downloadQueueTable.songId))
        .whereType<String>()
        .toSet();
  }

  /// Delete stale failed rows for [songIds] in one statement, so a fresh
  /// queue row replaces them instead of sitting beside them.
  Future<void> removeFailedForSongIds(Iterable<String> songIds) async {
    for (final chunk in chunked(songIds.toList(growable: false), 500)) {
      await (delete(downloadQueueTable)..where(
            (t) =>
                t.songId.isIn(chunk) &
                t.status.equalsValue(DownloadStatus.failed),
          ))
          .go();
    }
  }

  /// Batch-insert multiple queue items in a single transaction.
  Future<void> enqueueBatch(
    List<DownloadQueueTableCompanion> companions,
  ) async {
    if (companions.isEmpty) return;
    await batch((b) {
      b.insertAll(downloadQueueTable, companions);
    });
  }

  /// Update status and increment retry count atomically.
  Future<void> markForRetry(int id) async {
    // A custom update that names its table, so queue watchers (the Downloads
    // screen) see the row return to the queue.
    await customUpdate(
      'UPDATE download_queue SET status = ?, progress = 0, '
      'retry_count = retry_count + 1 WHERE id = ?',
      variables: <Variable<Object>>[
        Variable<String>(DownloadStatus.queued.name),
        Variable<int>(id),
      ],
      updates: <TableInfo<Table, Object?>>{downloadQueueTable},
      updateKind: UpdateKind.update,
    );
  }
}
