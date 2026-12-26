import 'package:drift/drift.dart';
import 'package:navis/src/database/tables/server_config_table.dart';

class PlaylistsTable extends Table {
  @override
  String get tableName => 'playlists';

  /// The server this row came from, null for a row with no owner yet. On a
  /// device playlist null is permanent.
  IntColumn get serverId => integer().nullable().references(
    ServerConfigTable,
    #id,
    onDelete: KeyAction.restrict,
  )();

  TextColumn get id => text()();

  TextColumn get name => text()();

  IntColumn get songCount => integer().nullable()();

  IntColumn get duration => integer().nullable()();

  TextColumn get owner => text().nullable()();

  BoolColumn get isPublic => boolean().nullable()();

  BoolColumn get isLocal => boolean().withDefault(const Constant(false))();

  BoolColumn get readOnly => boolean().nullable()();

  TextColumn get coverArt => text().nullable()();

  TextColumn get comment => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
