import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  group('HistoryDao recent searches', () {
    late NavisDatabase database;

    setUp(() {
      database = NavisDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await database.close();
    });

    Future<List<String>> recents() async =>
        (await database.historyDao.watchRecentSearches(limit: 100).first)
            .map((row) => row.query)
            .toList();

    test('clearRecentSearches keeps play history', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'),
      ]);
      await database
          .into(database.playHistoryTable)
          .insert(
            PlayHistoryTableCompanion.insert(
              songId: 'song-1',
              playedAt: DateTime.now(),
            ),
          );
      await database.historyDao.saveSearchQuery('low tide');

      await database.historyDao.clearRecentSearches();

      expect(await recents(), isEmpty);
      expect(
        await database.select(database.playHistoryTable).get(),
        hasLength(1),
      );
    }, skip: !sqliteAvailable);

    test('removeRecentSearch removes only that query', () async {
      await database.historyDao.saveSearchQuery('one');
      await database.historyDao.saveSearchQuery('two');

      await database.historyDao.removeRecentSearch('one');

      expect(await recents(), <String>['two']);
    }, skip: !sqliteAvailable);

    test('keeps the newest 20 after 25 saves', () async {
      for (var i = 0; i < 25; i++) {
        await database.historyDao.saveSearchQuery('query $i');
      }

      final kept = await recents();
      expect(kept, hasLength(20));
      expect(kept.first, 'query 24');
      expect(kept.last, 'query 5');
    }, skip: !sqliteAvailable);

    test('saving the same query in another case keeps one row', () async {
      await database.historyDao.saveSearchQuery('Low Tide');
      await database.historyDao.saveSearchQuery('other');
      await database.historyDao.saveSearchQuery('low tide');

      expect(await recents(), <String>['low tide', 'other']);
    }, skip: !sqliteAvailable);

    test('saving a query again moves it to the top', () async {
      await database.historyDao.saveSearchQuery('a');
      await database.historyDao.saveSearchQuery('b');
      await database.historyDao.saveSearchQuery('a');

      expect(await recents(), <String>['a', 'b']);
    }, skip: !sqliteAvailable);

    test('blank queries are not saved and the text is trimmed', () async {
      await database.historyDao.saveSearchQuery('   ');
      await database.historyDao.saveSearchQuery('  low tide ');

      expect(await recents(), <String>['low tide']);
    }, skip: !sqliteAvailable);
  });
}
