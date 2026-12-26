import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';

import '../../../helpers/test_database.dart';

ServerConfigTableCompanion _profile(String username) =>
    ServerConfigTableCompanion.insert(
      url: 'https://example.com',
      username: username,
      apiVersion: '1.16.1',
    );

void main() {
  late NavisDatabase database;

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<List<ServerConfigTableData>> rows() => (database.select(
    database.serverConfigTable,
  )..orderBy([(table) => OrderingTerm(expression: table.id)])).get();

  // saveServer refuses a second row, so the test puts it there itself.
  Future<(int, int)> twoRows() async {
    final first = await database
        .into(database.serverConfigTable)
        .insert(_profile('alice'));
    final second = await database
        .into(database.serverConfigTable)
        .insert(_profile('bob').copyWith(idKey: const Value('bbbbbbbb')));
    return (first, second);
  }

  final syncedAt = DateTime(2026, 1, 2, 3, 4, 5);

  Map<String, Future<void> Function(int id)> writes() => {
    'last sync': (id) => database.serverDao.updateLastSynced(id, syncedAt),
    'sync times': (id) => database.serverDao.updateSyncTimestamps(
      id,
      lastSynced: syncedAt,
      lastFullSynced: syncedAt,
    ),
    'capabilities': (id) => database.serverDao.updateCapabilities(id, '{}'),
    'signed out': (id) => database.serverDao.markSignedOut(id),
    'remote catalogue seen': (id) =>
        database.serverDao.markRemoteCatalogueSeen(id),
  };

  for (final name in const [
    'last sync',
    'sync times',
    'capabilities',
    'signed out',
    'remote catalogue seen',
  ]) {
    test('$name changes only the row whose id it got', () async {
      final (first, second) = await twoRows();
      final before = await rows();

      await writes()[name]!(second);

      final after = await rows();
      expect(after.first, before.first);
      expect(after.last, isNot(before.last));
      expect(after.first.id, first);
    });
  }

  test('reads take the first row', () async {
    final (first, _) = await twoRows();
    // Without an ORDER BY, SQLite now answers from the last row.
    await database.customStatement('PRAGMA reverse_unordered_selects = ON');

    expect(
      [
        (await database.serverDao.getActiveServer())!.id,
        (await database.serverDao.getRetainedServer())!.id,
        (await database.serverDao.watchActiveServer().first)!.id,
      ],
      [first, first, first],
    );
  });

  test(
    'a sync ending after its server row was replaced writes nothing',
    () async {
      await database.serverDao.saveServer(_profile('alice'));
      final old = (await database.serverDao.getActiveServer())!.id;
      await database.serverDao.clearServer();
      await database.serverDao.saveServer(_profile('bob'));
      final replacement = await rows();

      await database.serverDao.updateLastSynced(old, syncedAt);
      await database.serverDao.updateSyncTimestamps(old, lastSynced: syncedAt);
      await database.serverDao.updateCapabilities(old, '{}');

      expect(await rows(), replacement);
      expect(replacement.single.lastSynced, isNull);
    },
  );

  test('a removed profile is never read', () async {
    await database
        .into(database.serverConfigTable)
        .insert(
          _profile('gone').copyWith(
            idKey: const Value('bbbbbbbb'),
            removedAt: Value(syncedAt),
          ),
        );

    expect(await database.serverDao.getActiveServer(), isNull);
    expect(await database.serverDao.getRetainedServer(), isNull);
    expect(await database.serverDao.watchActiveServer().first, isNull);
  });

  test('a new profile gets the fingerprint of its account', () async {
    await database.serverDao.saveServer(_profile('alice'));

    final row = (await rows()).single;
    expect(row.idKey, '');
    expect(row.sourceType, 'subsonic');
    expect(
      row.fingerprint,
      accountFingerprintFor('https://example.com', 'alice'),
    );
  });

  for (final removedAt in [null, syncedAt]) {
    test('a keyed row (removed: ${removedAt != null}) neither blocks a new '
        'profile nor makes it fail', () async {
      final taken = accountFingerprintFor('https://example.com', 'alice');
      await database
          .into(database.serverConfigTable)
          .insert(
            _profile('alice').copyWith(
              idKey: const Value('bbbbbbbb'),
              fingerprint: Value(taken),
              removedAt: Value(removedAt),
            ),
          );

      await database.serverDao.saveServer(_profile('alice'));

      final added = (await rows()).last;
      expect(added.idKey, '');
      expect(added.fingerprint, isNot(taken));
      expect(added.fingerprint, isNotNull);
    });
  }

  test('signing out keeps the identity', () async {
    await database.serverDao.saveServer(_profile('alice'));
    final before = (await rows()).single;

    await database.serverDao.markSignedOut(before.id);

    expect(before.fingerprint, isNotNull);
    expect((await rows()).single, before.copyWith(isAuthenticated: false));
  });
}
