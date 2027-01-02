import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/cache_system_state_table.dart';

part 'cache_system_state_dao.g.dart';

@DriftAccessor(tables: [CacheSystemStateTable])
class CacheSystemStateDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$CacheSystemStateDaoMixin {
  new(super.attachedDatabase);

  static const int singletonId = 1;

  /// Row holding the one-time "2.0 Home defaults applied" marker (value 1006).
  /// Nothing clears it: cache resets never touch this table.
  static const int homeDefaultsId = 2;

  /// Row holding the one-time "2.0 Now Playing defaults applied" marker
  /// (value 1006). Same lifetime as [homeDefaultsId].
  static const int npDefaultsId = 3;

  /// Row holding the Performance Mode preference: absent is Auto, 1 is On,
  /// 2 is Off. Reset-proof like [homeDefaultsId]; Auto deletes the row.
  static const int performanceModeId = 4;

  /// Row caching the last Performance Mode device verdict
  /// (`checkVersion * 10 + tier`), so a cold start uses it before the check.
  static const int performanceTierId = 5;

  /// Row holding the one-time "Cover with What's Next retired on phones" marker
  /// (value 1006). Same lifetime as [homeDefaultsId].
  static const int nowPlayingLayoutRetiredId = 6;

  /// Row present from the moment a cache renewal or reset erases the old
  /// library until the next [singletonId] stamp, so a restart knows only a rebuild helps.
  /// 1 while erasing, then the epoch the library was erased for.
  static const int renewalStartedId = 7;

  /// The catalog generation the last library erase started from: a higher one
  /// means a catalog was committed since.
  static const int erasedGenerationId = 8;

  /// Whether no catalog was committed since the library erase that left
  /// [generation] behind: only what the erase kept is live then.
  Future<bool> nothingCommittedSinceErase(int generation) async =>
      await getVersion(id: erasedGenerationId) == generation;

  /// Whether a renewal or reset erased the library and no rebuild finished
  /// since.
  Stream<bool> watchRenewalUnfinished() =>
      (select(cacheSystemStateTable)
            ..where((table) => table.id.equals(renewalStartedId)))
          .watch()
          .map((rows) => rows.isNotEmpty);

  Future<int?> getVersion({int id = singletonId}) async {
    final row =
        await (select(cacheSystemStateTable)
              ..where((table) => table.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
    return row?.cacheSystemVersion;
  }

  Future<void> markVersion(int version, {int id = singletonId}) =>
      transaction(() async {
        await into(cacheSystemStateTable).insertOnConflictUpdate(
          CacheSystemStateTableCompanion.insert(
            id: Value<int>(id),
            cacheSystemVersion: version,
          ),
        );
        if (id == singletonId) await clearVersion(id: renewalStartedId);
      });

  Future<void> clearVersion({int id = singletonId}) => (delete(
    cacheSystemStateTable,
  )..where((table) => table.id.equals(id))).go();
}
