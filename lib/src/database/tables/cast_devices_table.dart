import 'package:drift/drift.dart';
import 'package:navis/src/database/tables/string_list_converter.dart';

/// Per-receiver cast settings plus the known-devices list. A row with a null
/// [name] only holds settings (written before the device was connected or
/// added by hand) and is never listed. Account sign-out, wipe and the library
/// reset keep these rows: they describe the LAN, not the account.
class CastDevicesTable extends Table {
  @override
  String get tableName => 'cast_devices';

  /// UPnP UDN (Cast device id later).
  TextColumn get id => text()();

  /// `CastDeviceKind.name`.
  TextColumn get kind => text().withDefault(const Constant('upnp'))();

  TextColumn get name => text().nullable()();

  /// Last known device-description URL.
  TextColumn get location => text().nullable()();

  BoolColumn get manual => boolean().withDefault(const Constant(false))();

  /// Epoch milliseconds.
  IntColumn get lastSeen => integer().withDefault(const Constant(0))();

  BoolColumn get gapless => boolean().withDefault(const Constant(true))();

  /// Enabled compatibility flag ids, in the order the user enabled them.
  /// Also holds the reserved id `audio_processing_off` (CastAudioProcessing.off);
  /// it is not a compatibility flag and the store hides it from the flag lists.
  TextColumn get enabledFlags => text()
      .map(const StringListConverter())
      .withDefault(const Constant('[]'))();

  IntColumn get volumeStep => integer().withDefault(const Constant(5))();

  /// `CastStreamMode.name`; unknown values read as proxy.
  TextColumn get streamMode => text().withDefault(const Constant('proxy'))();

  /// Null until the receiver has been probed.
  BoolColumn get supportsSetNext => boolean().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
