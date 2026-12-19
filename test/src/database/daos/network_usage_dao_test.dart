import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/network_usage_meter.dart';

void main() {
  group('NetworkUsageDao', () {
    late NavisDatabase database;

    setUp(() {
      database = NavisDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await database.close();
    });

    test('prune failure can be swallowed by catchError', () async {
      final dao = database.networkUsageDao;
      final now = DateTime(2026, 6, 5, 12);
      await dao.recordUsage(
        category: NetworkUsageCategory.audioStream.key,
        networkType: 'wifi',
        bytes: 1,
        occurredAt: now.subtract(const Duration(days: 40)),
      );
      await database.customStatement(
        'CREATE TRIGGER block_delete BEFORE DELETE ON network_usage_events '
        "BEGIN SELECT RAISE(ABORT, 'damaged'); END",
      );

      // Future<int> returned as Future<void> made this throw ArgumentError.
      await dao.pruneOlderThan(now).catchError((Object _) {});
    });

    test('aggregates, prunes, and clears usage rows', () async {
      final dao = database.networkUsageDao;
      final now = DateTime(2026, 6, 5, 12);
      final old = now.subtract(const Duration(days: 40));

      await dao.recordUsage(
        category: NetworkUsageCategory.audioStream.key,
        networkType: 'cellular',
        bytes: 1024,
        occurredAt: now,
      );
      await dao.recordUsage(
        category: NetworkUsageCategory.audioStream.key,
        networkType: 'cellular',
        bytes: 2048,
        occurredAt: now.add(const Duration(minutes: 1)),
      );
      await dao.recordUsage(
        category: NetworkUsageCategory.coverArt.key,
        networkType: 'wifi',
        bytes: 512,
        requestCount: 2,
        occurredAt: now,
      );
      await dao.recordUsage(
        category: NetworkUsageCategory.download.key,
        networkType: 'wifi',
        bytes: 4096,
        occurredAt: old,
      );

      final total = await dao
          .watchTotalSince(now.subtract(const Duration(days: 1)))
          .first;
      expect(total.bytes, 3584);
      expect(total.requestCount, 4);

      final categoryTotals = await dao
          .watchCategoryTotalsSince(now.subtract(const Duration(days: 1)))
          .first;
      expect(categoryTotals, hasLength(2));
      final audio = categoryTotals.firstWhere(
        (row) => row.category == NetworkUsageCategory.audioStream.key,
      );
      expect(audio.networkType, 'cellular');
      expect(audio.bytes, 3072);
      expect(audio.requestCount, 2);

      final coverArt = categoryTotals.firstWhere(
        (row) => row.category == NetworkUsageCategory.coverArt.key,
      );
      expect(coverArt.networkType, 'wifi');
      expect(coverArt.bytes, 512);
      expect(coverArt.requestCount, 2);

      await dao.pruneOlderThan(now.subtract(const Duration(days: 30)));
      final afterPrune = await dao
          .watchTotalSince(now.subtract(const Duration(days: 365)))
          .first;
      expect(afterPrune.bytes, 3584);

      await dao.clearAll();
      final afterClear = await dao
          .watchTotalSince(now.subtract(const Duration(days: 365)))
          .first;
      expect(afterClear.bytes, 0);
      expect(afterClear.requestCount, 0);
    });
  });

  test(
    'meter aggregates requests in memory and writes them on flush',
    () async {
      final database = NavisDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final meter = NetworkUsageMeter(
        dao: database.networkUsageDao,
        readNetworkType: () => NetworkType.wifi,
        now: () => DateTime(2026, 6, 5, 12),
      );
      for (var i = 0; i < 50; i++) {
        meter.record(
          category: NetworkUsageCategory.librarySync,
          bytes: 100,
          operation: '/rest/getAlbum.view',
        );
      }
      final before = await database.networkUsageDao
          .watchTotalSince(DateTime(2026))
          .first;
      expect(before.requestCount, 0);

      await meter.flush();
      final after = await database.networkUsageDao
          .watchTotalSince(DateTime(2026))
          .first;
      expect(after.bytes, 5000);
      expect(after.requestCount, 50);
    },
  );
}
