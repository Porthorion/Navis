import 'package:drift/drift.dart';
import 'package:navis/src/database/database_utils.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/star_sync_queue_table.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/song_id_utils.dart';

part 'star_sync_dao.g.dart';

@DriftAccessor(tables: [StarSyncQueueTable])
class StarSyncDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$StarSyncDaoMixin {
  new(super.attachedDatabase);

  static const dispatchLeaseTtl = Duration(minutes: 1);

  /// The longest waits stored after a failed send. Only a server's own
  /// Retry-After may be longer, stored as [retryAfterFailure].
  static const maxRetryWait = Duration(hours: 1);
  static const authenticationRetryWait = Duration(days: 1);
  static const retryAfterFailure = 'retryAfter';

  Future<bool> acquireDispatchLease(String owner, DateTime now) =>
      transaction(() async {
        await customStatement(
          'INSERT INTO annotation_dispatch_lease (id, owner_token, expires_at) '
          'VALUES (1, ?, ?) ON CONFLICT(id) DO UPDATE SET owner_token = excluded.owner_token, '
          'expires_at = excluded.expires_at WHERE annotation_dispatch_lease.expires_at <= ? '
          // Further ahead than any lease lasts: the clock was set back. Twice
          // the TTL, so that a corrected second does not take a live one.
          'OR annotation_dispatch_lease.expires_at > ?',
          [
            owner,
            now.add(dispatchLeaseTtl).millisecondsSinceEpoch ~/ 1000,
            now.millisecondsSinceEpoch ~/ 1000,
            now.add(dispatchLeaseTtl * 2).millisecondsSinceEpoch ~/ 1000,
          ],
        );
        final row = await customSelect(
          'SELECT owner_token FROM annotation_dispatch_lease WHERE id = 1',
        ).getSingle();
        return row.read<String>('owner_token') == owner;
      });

  Future<bool> renewDispatchLease(String owner, DateTime now) async =>
      await customUpdate(
        'UPDATE annotation_dispatch_lease SET expires_at = ? WHERE id = 1 AND owner_token = ? AND expires_at > ?',
        variables: [
          Variable.withDateTime(now.add(dispatchLeaseTtl)),
          Variable.withString(owner),
          Variable.withDateTime(now),
        ],
      ) ==
      1;

  Future<void> releaseDispatchLease(String owner) => customStatement(
    'DELETE FROM annotation_dispatch_lease WHERE id = 1 AND owner_token = ?',
    [owner],
  );

  /// Ownership and acknowledgement share the SQLite writer transaction.
  Future<bool> withDispatchLease(
    String owner,
    DateTime now,
    Future<void> Function() write,
  ) => transaction(() async {
    final owned = await customUpdate(
      'UPDATE annotation_dispatch_lease SET owner_token = owner_token '
      'WHERE id = 1 AND owner_token = ? AND expires_at > ?',
      variables: [Variable.withString(owner), Variable.withDateTime(now)],
    );
    if (owned != 1) return false;
    await write();
    return true;
  });

  /// Toggles the like of [songId] and returns its new state, or null when the
  /// song is a remote catalog copy (`ext-`, or flagged external): the server cannot address it, so
  /// nothing is starred locally or queued. Callers show the "not available
  /// for remote tracks" notice where there is UI.
  Future<bool?> toggleSongStarred(String songId) => transaction(() async {
    // A row the catalogue flagged external (`pl-deezer-*`, ...) is refused
    // too, whatever its id looks like.
    final flagged = await customSelect(
      'SELECT 1 FROM songs WHERE id = ? AND is_external = 1',
      variables: [Variable.withString(songId)],
      readsFrom: {attachedDatabase.songsTable},
    ).get();
    if (!isServerAddressableSongId(songId) || flagged.isNotEmpty) {
      AppLogger.info('StarSyncDao: like refused for remote song $songId');
      return null;
    }
    final liked =
        await attachedDatabase.libraryDao.getSongStarred(songId) == null;
    await setStarred(itemId: songId, itemType: 'song', liked: liked);
    return liked;
  });

  /// Clears the local like of remote catalog copies (`ext-`, `remote-`, or
  /// flagged external) and
  /// their pending deliveries, returning how many songs lost it. Local only:
  /// the server resolves such an id to the library song, so an unstar sent
  /// for it would unstar that song. With [keepUnsent], a like whose star has
  /// not been sent yet (a pending star row) is left alone.
  Future<int> dropRemoteSongLikes({bool keepUnsent = false}) => transaction(
    () async {
      const flagged = '(SELECT id FROM songs WHERE is_external = 1)';
      const remoteId =
          "(id LIKE 'ext-%' OR id LIKE 'remote-%' OR id IN $flagged)";
      const remoteItem =
          "(item_id LIKE 'ext-%' OR item_id LIKE 'remote-%' "
          'OR item_id IN $flagged)';
      const unsent =
          "EXISTS (SELECT 1 FROM star_sync_queue q WHERE q.item_type = 'song' "
          "AND q.operation = 'star' AND q.action = 'star' "
          'AND q.item_id = songs.id)';
      final dropped = await customUpdate(
        'UPDATE songs SET starred = NULL WHERE starred IS NOT NULL '
        'AND $remoteId${keepUnsent ? ' AND NOT $unsent' : ''}',
        updates: {attachedDatabase.songsTable},
      );
      await customUpdate(
        "DELETE FROM star_sync_queue WHERE item_type = 'song' AND $remoteItem"
        "${keepUnsent ? " AND action <> 'star'" : ''}",
        updates: {starSyncQueueTable},
      );
      return dropped;
    },
  );

  /// Clears the local like of songs (or, with [itemType], albums or artists)
  /// the server no longer has and drops their pending deliveries, without
  /// queueing an unstar: the server would only retry it forever for an id it
  /// no longer knows.
  Future<void> clearSongLikesLocally(
    Iterable<String> songIds, {
    String itemType = 'song',
  }) {
    final ids = songIds.toList(growable: false);
    return transaction(() async {
      for (final id in ids) {
        await attachedDatabase.libraryDao.setEntityStarred(itemType, id, null);
      }
      for (final chunk in chunked(ids, 500)) {
        await (delete(starSyncQueueTable)..where(
              (t) =>
                  t.itemType.equals(itemType) &
                  t.operation.equals('star') &
                  t.itemId.isIn(chunk),
            ))
            .go();
      }
    });
  }

  /// Persist a local star and its delivery version in the same transaction.
  Future<void> setStarred({
    required String itemId,
    required String itemType,
    required bool liked,
  }) {
    return transaction(() async {
      final at = liked ? DateTime.now() : null;
      await attachedDatabase.libraryDao.setEntityStarred(itemType, itemId, at);
      await queueStarAction(
        itemId: itemId,
        itemType: itemType,
        action: liked ? 'star' : 'unstar',
      );
    });
  }

  Future<void> setRating({
    required String itemId,
    required String itemType,
    required int rating,
  }) {
    final normalized = rating.clamp(0, 5);
    return transaction(() async {
      final value = normalized == 0 ? null : normalized;
      await attachedDatabase.libraryDao.setEntityRating(
        itemType,
        itemId,
        value,
      );
      await queueAction(
        itemId: itemId,
        itemType: itemType,
        operation: 'rating',
        action: '$normalized',
      );
    });
  }

  /// Supersedes only the same annotation field. The new auto-increment ID is
  /// its delivery version, so an older acknowledgement cannot delete it.
  Future<void> queueStarAction({
    required String itemId,
    required String itemType,
    required String action,
  }) {
    if (!const ['song', 'album', 'artist'].contains(itemType) ||
        !const ['star', 'unstar'].contains(action)) {
      throw ArgumentError('Invalid star operation');
    }
    return queueAction(
      itemId: itemId,
      itemType: itemType,
      operation: 'star',
      action: action,
    );
  }

  /// Replaces the queued action of one field, without a journal row. A
  /// [carried] value (an identity remap copying what the old row already held)
  /// is not a user write: its row id is negative, so it loses a same-second
  /// tie against a real write, whose ids are positive.
  Future<void> queueAction({
    required String itemId,
    required String itemType,
    required String operation,
    required String action,
    DateTime? queuedAt,
    bool carried = false,
  }) {
    return transaction(() async {
      // Below the clock's negative as well as every row: an id whose send may
      // still be in flight must not be handed out again.
      final id = carried
          ? (await customSelect(
              'SELECT MIN(COALESCE(MIN(id), 0), ?) - 1 AS id '
              'FROM star_sync_queue',
              variables: [
                Variable.withInt(-DateTime.now().microsecondsSinceEpoch),
              ],
            ).getSingle()).read<int>('id')
          : null;
      await (delete(starSyncQueueTable)..where(
            (t) =>
                t.itemId.equals(itemId) &
                t.itemType.equals(itemType) &
                t.operation.equals(operation),
          ))
          .go();
      await into(starSyncQueueTable).insert(
        StarSyncQueueTableCompanion.insert(
          id: Value.absentIfNull(id),
          itemId: itemId,
          itemType: itemType,
          action: action,
          operation: Value(operation),
          queuedAt: queuedAt ?? DateTime.now(),
        ),
      );
    });
  }

  /// Get all pending star/unstar operations in queue order.
  Future<List<StarSyncQueueTableData>> getPendingActions({String? operation}) {
    final query = select(starSyncQueueTable)
      ..orderBy([(t) => OrderingTerm.asc(t.id)]);
    if (operation != null) {
      query.where((row) => row.operation.equals(operation));
    }
    return query.get();
  }

  /// False for a song annotation addressed to a remote catalog copy.
  static Expression<bool> _isDeliverable(StarSyncQueueTable t) =>
      t.itemType.equals('song').not() |
      (t.itemId.like('ext-%').not() & t.itemId.like('remote-%').not());

  Future<StarSyncQueueTableData?> nextDue(DateTime now) {
    return (select(starSyncQueueTable)
          ..where(
            (t) =>
                (t.notBefore.isNull() |
                    t.notBefore.isSmallerOrEqualValue(now)) &
                // Remote copies are never delivered: the starred sync owns
                // what is left of them (a server would resolve the id to
                // the library song).
                _isDeliverable(t),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.id)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<bool> isCurrent(int id) async =>
      (await (select(
        starSyncQueueTable,
      )..where((t) => t.id.equals(id))).getSingleOrNull()) !=
      null;

  Future<void> recordFailure(
    StarSyncQueueTableData entry, {
    required String errorType,
    required DateTime retryAt,
  }) async {
    await (update(
      starSyncQueueTable,
    )..where((t) => t.id.equals(entry.id))).write(
      StarSyncQueueTableCompanion(
        attemptCount: Value(entry.attemptCount + 1),
        notBefore: Value(retryAt),
        lastErrorType: Value(errorType),
      ),
    );
  }

  Stream<List<StarSyncQueueTableData>> watchPendingActions() =>
      select(starSyncQueueTable).watch();

  Future<void> releaseAuthenticationFailures() =>
      _releaseFailures(const ['authentication']);

  /// The second name is what earlier builds stored.
  Future<void> releaseConnectionFailures() =>
      _releaseFailures(const ['connection', 'SubsonicConnectionException']);

  /// A clock set back stretches a stored wait: one further ahead than its
  /// maximum is due again. The error type stays.
  Future<void> releaseStretchedWaits(DateTime now) async {
    await (update(starSyncQueueTable)..where(
          (t) =>
              (t.lastErrorType.equals('authentication') &
                  t.notBefore.isBiggerThanValue(
                    now.add(authenticationRetryWait),
                  )) |
              (t.lastErrorType.isNotValue('authentication') &
                  t.lastErrorType.isNotValue(retryAfterFailure) &
                  t.notBefore.isBiggerThanValue(now.add(maxRetryWait))),
        ))
        .write(const StarSyncQueueTableCompanion(notBefore: Value(null)));
  }

  Future<void> _releaseFailures(List<String> errorTypes) async {
    await (update(
      starSyncQueueTable,
    )..where((t) => t.lastErrorType.isIn(errorTypes))).write(
      const StarSyncQueueTableCompanion(
        notBefore: Value(null),
        lastErrorType: Value(null),
      ),
    );
  }

  /// Remove a single delivered action from the queue. The journal row keeps a
  /// sync run that read the server before delivery from undoing the local
  /// value, once the queue row no longer protects it (#542).
  Future<int> removeAction(int id) => transaction(() async {
    final row = await (select(
      starSyncQueueTable,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return 0;
    await attachedDatabase.libraryDao.recordLocalMutation(
      entityType: row.itemType,
      entityId: row.itemId,
      operation: row.operation,
    );
    return await (delete(
      starSyncQueueTable,
    )..where((t) => t.id.equals(id))).go();
  });

  /// Clear all pending actions (e.g., after sign-out).
  Future<int> clearAll() {
    return delete(starSyncQueueTable).go();
  }
}
