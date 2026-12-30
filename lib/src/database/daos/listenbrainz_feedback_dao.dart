import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/listenbrainz_feedback_queue_table.dart';

part 'listenbrainz_feedback_dao.g.dart';

@DriftAccessor(tables: [ListenBrainzFeedbackQueueTable])
class ListenBrainzFeedbackDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$ListenBrainzFeedbackDaoMixin {
  new(super.attachedDatabase);

  static const _maxDelayMinutes = 60;

  Future<void> queueFeedback({
    required String songId,
    required int score,
    required String title,
    required String artist,
    String? album,
    String? recordingMbid,
  }) {
    final now = DateTime.now();
    return transaction(() async {
      await (delete(
        listenBrainzFeedbackQueueTable,
      )..where((t) => t.songId.equals(songId))).go();
      await into(listenBrainzFeedbackQueueTable).insert(
        ListenBrainzFeedbackQueueTableCompanion.insert(
          songId: songId,
          score: score,
          title: title,
          artist: artist,
          album: Value(album),
          recordingMbid: Value(recordingMbid),
          queuedAt: now,
          nextAttemptAt: now,
          attempts: const Value(0),
          lastError: const Value(null),
        ),
      );
    });
  }

  Future<bool> hasFeedback(String songId) async => (await (select(
    listenBrainzFeedbackQueueTable,
  )..where((t) => t.songId.equals(songId))).get()).isNotEmpty;

  /// Likes whose wait is over. A wait longer than the longest one was set while
  /// the clock was wrong, so it counts as over too.
  Future<List<ListenBrainzFeedbackQueueTableData>> getDueFeedback({
    required DateTime now,
    int limit = 25,
  }) {
    return (select(listenBrainzFeedbackQueueTable)
          ..where(
            (t) =>
                t.nextAttemptAt.isSmallerOrEqualValue(now) |
                t.nextAttemptAt.isBiggerThanValue(
                  now.add(const Duration(minutes: _maxDelayMinutes)),
                ),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.nextAttemptAt)])
          ..limit(limit))
        .get();
  }

  /// When the earliest waiting like may be tried, or null with none waiting.
  Future<DateTime?> getNextAttemptAt({required DateTime now}) async {
    if ((await getDueFeedback(now: now, limit: 1)).isNotEmpty) {
      return now;
    }
    final earliest =
        await (select(listenBrainzFeedbackQueueTable)
              ..orderBy([(t) => OrderingTerm.asc(t.nextAttemptAt)])
              ..limit(1))
            .getSingleOrNull();
    return earliest?.nextAttemptAt;
  }

  Future<int> removeFeedback(int id) {
    return (delete(
      listenBrainzFeedbackQueueTable,
    )..where((t) => t.id.equals(id))).go();
  }

  Future<void> markAttemptFailed(
    ListenBrainzFeedbackQueueTableData entry,
    String error,
  ) {
    final attempts = entry.attempts + 1;
    final delayMinutes = attempts >= 6 ? _maxDelayMinutes : 1 << (attempts - 1);
    return (update(
      listenBrainzFeedbackQueueTable,
    )..where((t) => t.id.equals(entry.id))).write(
      ListenBrainzFeedbackQueueTableCompanion(
        attempts: Value(attempts),
        nextAttemptAt: Value(
          DateTime.now().add(Duration(minutes: delayMinutes)),
        ),
        lastError: Value(error),
      ),
    );
  }

  Future<void> updateRecordingMbid(int id, String recordingMbid) {
    return (update(
      listenBrainzFeedbackQueueTable,
    )..where((t) => t.id.equals(id))).write(
      ListenBrainzFeedbackQueueTableCompanion(
        recordingMbid: Value(recordingMbid),
      ),
    );
  }

  Future<int> clearAll() {
    return delete(listenBrainzFeedbackQueueTable).go();
  }
}
