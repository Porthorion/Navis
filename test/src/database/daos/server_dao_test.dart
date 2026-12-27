import 'dart:async';

import 'package:drift/drift.dart'
    show OrderingTerm, QueryExecutor, QueryInterceptor, Value;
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

/// Reads the rows of the next `server_config` query, then holds the answer.
class _HeldSelect extends QueryInterceptor {
  Completer<void>? gate;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final held = statement.contains('server_config') ? gate : null;
    if (held != null) gate = null;
    final rows = await executor.runSelect(statement, args);
    await held?.future;
    return rows;
  }
}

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

  test('loading keys includes removed rows and never an empty key', () async {
    final (first, second) = await twoRows();
    await (database.update(database.serverConfigTable)
          ..where((row) => row.id.equals(second)))
        .write(ServerConfigTableCompanion(removedAt: Value(syncedAt)));

    expect(database.serverDao.knownIdKeys, isEmpty);
    await database.serverDao.loadIdKeys();

    expect(database.serverDao.idKeyOf(first), '');
    expect(database.serverDao.idKeyOf(second), 'bbbbbbbb');
    expect(database.serverDao.idKeyOf(null), '');
    expect(database.serverDao.knownIdKeys, {'bbbbbbbb'});
  });

  test('an insert that lands while keys load stays known', () async {
    final held = _HeldSelect();
    final gated = createTestDatabase(interceptor: held);
    addTearDown(gated.close);
    await gated.serverDao.getRetainedServer(); // Open before holding a read.

    final answer = Completer<void>();
    held.gate = answer;
    final load = gated.serverDao.loadIdKeys();
    await pumpEventQueue();
    await gated.serverDao.saveServer(
      _profile('alice').copyWith(idKey: const Value('cccccccc')),
    );
    answer.complete();
    await load;

    expect(gated.serverDao.knownIdKeys, {'cccccccc'});
  });

  test('a failed load of the keys is tried again', () async {
    final reads = KeyReads();
    final flaky = createTestDatabase(interceptor: reads);
    addTearDown(flaky.close);
    await flaky
        .into(flaky.serverConfigTable)
        .insert(_profile('bob').copyWith(idKey: const Value('bbbbbbbb')));

    reads.fail = true;
    await expectLater(flaky.serverDao.loadIdKeys(), throwsStateError);
    reads.fail = false;
    await flaky.serverDao.loadIdKeys();

    expect(flaky.serverDao.knownIdKeys, {'bbbbbbbb'});
  });
}
