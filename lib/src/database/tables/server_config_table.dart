import 'package:drift/drift.dart';

class ServerConfigTable extends Table {
  @override
  String get tableName => 'server_config';

  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text().nullable()();

  TextColumn get url => text()();

  TextColumn get username => text()();

  TextColumn get apiVersion => text()();

  TextColumn get capabilities => text().nullable()();

  DateTimeColumn get lastSynced => dateTime().nullable()();

  DateTimeColumn get lastFullSynced => dateTime().nullable()();

  /// Whether this retained server profile currently has usable credentials.
  ///
  /// The row itself survives a keep-data sign-out so its sync state remains
  /// attached to the committed local catalog.
  BoolColumn get isAuthenticated =>
      boolean().withDefault(const Constant(true))();

  /// The second address of the same server, credential-free. `url` stays the
  /// identity; this one is transport only.
  TextColumn get alternateUrl => text().nullable()();

  /// True when [alternateUrl] is the home (internal) address and `url` the
  /// outside one; false for the reverse.
  BoolColumn get alternateIsInternal =>
      boolean().withDefault(const Constant(false))();

  /// True when the server only accepts legacy (`p=enc:`) authentication,
  /// found by the sign-in probe. Never true for remote plain http.
  BoolColumn get useLegacyAuth =>
      boolean().withDefault(const Constant(false))();

  /// True once a search on this server returned a remote-catalogue item.
  /// Never reset; it only decides whether Settings offers Show Remote Results.
  BoolColumn get remoteCatalogueSeen =>
      boolean().withDefault(const Constant(false))();

  // Identity (schema 143). The two unique indexes on [idKey] and [fingerprint]
  // are created by the database, so upgraded files get them too.

  TextColumn get sourceType => text().withDefault(const Constant('subsonic'))();

  /// Empty for the one profile of today, a random suffix for any further row.
  /// Never changes: ids of this profile's rows will be built from it.
  TextColumn get idKey => text().withDefault(const Constant(''))();

  /// The account this row was created for, or had when it was upgraded
  /// (`accountFingerprintFor`). Kept when the address is edited.
  TextColumn get fingerprint => text().nullable()();

  TextColumn get sourceData => text().nullable()();

  /// Set on a removed profile, which no read returns.
  DateTimeColumn get removedAt => dateTime().nullable()();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}
