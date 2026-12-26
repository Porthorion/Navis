import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/source_id.dart';

/// While a server exists, every song, album, artist and server playlist has
/// the owner its id names, and a device playlist has none (I7).
///
/// Each table in [tables] must hold at least one server row, so that a flow
/// that wrote nothing cannot pass.
Future<void> expectOwned(
  NavisDatabase db, {
  Set<String> tables = const {'songs', 'albums', 'artists', 'playlists'},
}) async {
  final servers = {
    for (final row in await db.select(db.serverConfigTable).get())
      row.idKey: row.id,
  };
  expect(servers, isNotEmpty, reason: 'no server: nothing to own a row');
  for (final table in ['songs', 'albums', 'artists', 'playlists']) {
    final rows = await db
        .customSelect(
          'SELECT id, server_id, '
          '${table == 'playlists' ? 'is_local' : '0 AS is_local'} FROM $table',
        )
        .get();
    var owned = 0;
    for (final row in rows) {
      final id = row.read<String>('id');
      final device = row.read<bool>('is_local');
      if (!device) owned++;
      expect(
        row.read<int?>('server_id'),
        device ? null : servers[parseSourceId(id, servers.keys.toSet()).idKey],
        reason: 'owner of $table $id',
      );
    }
    if (tables.contains(table)) {
      expect(owned, isPositive, reason: 'no server row in $table');
    }
  }
}
