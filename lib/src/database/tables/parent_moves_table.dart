import 'package:drift/drift.dart';

/// Songs seen leaving a liked or rated album or artist for another one: the
/// only old-to-new link when a server changes a parent id but keeps song ids.
/// Cleared at sign-out.
class ParentMoveTable extends Table {
  @override
  String get tableName => 'parent_moves';

  /// 'album' or 'artist'.
  TextColumn get parentType => text()();

  TextColumn get oldId => text()();
  TextColumn get songId => text()();
  TextColumn get targetId => text()();

  /// Set when the old album still listed songs after this one had left: the
  /// row is kept, but is asked about again only once another song leaves.
  BoolColumn get settled => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {parentType, oldId, songId};
}
