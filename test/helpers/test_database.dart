import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

NavisDatabase createTestDatabase({File? file, QueryInterceptor? interceptor}) {
  // Close query streams as soon as their last listener leaves. Otherwise
  // drift keeps them for one event-loop turn with a timer, which widget tests
  // report as pending when auto-disposed providers release a stream while the
  // widget tree is torn down.
  // Every call builds its own executor, so drift's "created NavisDatabase
  // multiple times" race (two instances sharing one executor) cannot happen
  // here; tests that open two databases would otherwise trip the CI
  // blocking-warning scan. A production NavisDatabase opened twice still warns.
  final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  try {
    final QueryExecutor executor = file == null
        ? NativeDatabase.memory(setup: registerSearchFoldFunction)
        : NativeDatabase(file, setup: registerSearchFoldFunction);
    return NavisDatabase(
      DatabaseConnection(
        interceptor == null ? executor : executor.interceptWith(interceptor),
        closeStreamsSynchronously: true,
      ),
    );
  } finally {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous;
  }
}

List<Override> withTestDatabase(
  NavisDatabase database, {
  List<Override> overrides = const <Override>[],
}) {
  return <Override>[
    navisDatabaseProvider.overrideWithValue(database),
    ...overrides,
  ];
}

/// Sees the read of all profile keys, the one `server_config` select without a
/// condition, and can make it fail.
class KeyReads extends QueryInterceptor {
  bool fail = false;
  void Function()? onRead;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('server_config') && !statement.contains('WHERE')) {
      onRead?.call();
      if (fail) throw StateError('synthetic read failure');
    }
    return executor.runSelect(statement, args);
  }
}

/// Whether the native SQLite3 library is available on this machine.
///
/// Use this to skip database-dependent tests in environments where the native
/// library is not bundled (e.g. some CI runners). With `NAVIS_REQUIRE_SQLITE=1`
/// (tool/check.sh and CI) a missing library throws instead, so the database
/// suites cannot pass with every test skipped.
bool get sqliteAvailable => checkSqliteAvailable(
  () => sqlite3.openInMemory().close(),
  require: Platform.environment['NAVIS_REQUIRE_SQLITE'] == '1',
);

@visibleForTesting
bool checkSqliteAvailable(void Function() open, {required bool require}) {
  try {
    open();
    return true;
  } on Object catch (error) {
    if (require) {
      throw StateError(
        'NAVIS_REQUIRE_SQLITE=1 but native SQLite3 is unavailable ($error); '
        'database tests would be silently skipped.',
      );
    }
    return false;
  }
}

Future<List<LibraryRecoveryReviewTableData>> pendingRecoveryReviews(
  NavisDatabase database,
  int serverId,
) =>
    (database.select(database.libraryRecoveryReviewTable)..where(
          (table) =>
              table.serverId.equals(serverId) &
              table.disposition.equals('pending'),
        ))
        .get();

/// Two liked songs (`liked-1`, newest, then `liked-2`) and a liked album whose
/// two songs are not liked.
Future<void> seedLikedSongsAndLikedAlbum(NavisDatabase database) async {
  await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
    AlbumsTableCompanion.insert(
      id: 'liked-album',
      name: 'Liked Album',
      starred: Value(DateTime.utc(2026, 1, 3)),
    ),
  ]);
  await database.libraryDao.upsertSongs(<SongsTableCompanion>[
    SongsTableCompanion.insert(
      id: 'liked-1',
      title: 'First liked',
      starred: Value(DateTime.utc(2026, 1, 2)),
    ),
    SongsTableCompanion.insert(
      id: 'liked-2',
      title: 'Second liked',
      starred: Value(DateTime.utc(2026, 1, 1)),
    ),
    for (final id in <String>['album-only-1', 'album-only-2'])
      SongsTableCompanion.insert(
        id: id,
        title: id,
        albumId: const Value('liked-album'),
      ),
  ]);
}
