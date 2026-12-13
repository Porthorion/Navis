import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

/// The UPnP compatibility flags. Ids are frozen (stored in `cast_devices` and
/// used as their own label key); a removed id is ignored on read and kept on
/// write, so downgrades and re-adds lose nothing.
const kUpnpCompatibilityFlags = [
  CastCompatibilityFlag(id: 'poll_only', labelKey: 'poll_only'),
  CastCompatibilityFlag(id: 'stop_before_load', labelKey: 'stop_before_load'),
  CastCompatibilityFlag(
    id: 'plain_protocol_info',
    labelKey: 'plain_protocol_info',
  ),
  CastCompatibilityFlag(
    id: 'always_transcode_mp3',
    labelKey: 'always_transcode_mp3',
  ),
  CastCompatibilityFlag(id: 'no_volume', labelKey: 'no_volume'),
];

/// Sonos offers two toggles (default off); `poll_only` and
/// `plain_protocol_info` are always on for Sonos and not shown.
const kSonosCompatibilityFlags = [
  CastCompatibilityFlag(
    id: 'always_transcode_mp3',
    labelKey: 'always_transcode_mp3',
  ),
  CastCompatibilityFlag(id: 'no_volume', labelKey: 'no_volume'),
];

/// The flag list a [kind] offers; UPnP's for everything but Sonos.
// ponytail: UPnP and Sonos only; Cast rows (phase 4) pick their own list.
List<CastCompatibilityFlag> compatibilityFlagsFor(CastDeviceKind? kind) =>
    kind == CastDeviceKind.sonos
    ? kSonosCompatibilityFlags
    : kUpnpCompatibilityFlags;

/// Stored in `enabledFlags` as the `off` state of [CastAudioProcessing], so no
/// schema change: [CastDeviceSettingsStore.write] already keeps ids it does
/// not know.
const _audioProcessingOffId = 'audio_processing_off';

/// Reserved like [_audioProcessingOffId]: the renderer rejected rendered
/// files three times. [CastDeviceSettingsStore.write] keeps it (setting
/// `off` clears it, so a later `auto` renders again).
const _noRenderedId = 'no_rendered';

/// Dated like [_noRenderedId] (`<prefix><epochDay>`), so a device is retried
/// after a firmware update: crossfade tripped its auto-off (A2).
const _noCrossfadePrefix = 'no_crossfade:';
const _noCrossfadeDays = 30;
const _xfStallPrefix = 'xf_stall:';
const _xfStallDays = 14;

bool _dated(String id) =>
    id.startsWith(_noCrossfadePrefix) || id.startsWith(_xfStallPrefix);

/// The ids of [stored] that carry [prefix] and are at most [days] old.
Iterable<String> _live(
  Iterable<String> stored,
  String prefix,
  int days,
  int today,
) => stored.where((id) {
  final day = id.startsWith(prefix)
      ? int.tryParse(id.substring(prefix.length))
      : null;
  // A future-dated id (the clock moved back) counts as expired.
  return day != null && day <= today && today - day <= days;
});

final _knownFlagIds = {for (final f in kUpnpCompatibilityFlags) f.id};

int _clampStep(int step) => step.clamp(1, 25);

/// Device settings and known devices in the `cast_devices` table. `write`
/// never touches the identity columns and `remember` never touches the
/// settings, so each can run first.
class DriftCastDeviceSettingsStore implements CastDeviceSettingsStore {
  const new(this._db, {this._now = DateTime.now});

  final NavisDatabase _db;
  final DateTime Function() _now;

  int get _today =>
      _now().toUtc().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

  $CastDevicesTableTable get _table => _db.castDevicesTable;

  Future<CastDevicesTableData?> _row(String id) =>
      (_db.select(_table)..where((t) => t.id.equals(id))).getSingleOrNull();

  @override
  Future<CastDeviceSettings> read(
    String deviceId, {
    CastDeviceKind? kind,
  }) async {
    final row = await _row(deviceId);
    // A settings-only row (never remembered, no name) carries the column
    // default, not a real kind.
    final stored = row?.name == null
        ? null
        : CastDeviceKind.values.asNameMap()[row?.kind];
    return CastDeviceSettings(
      deviceId: deviceId,
      gapless: row?.gapless ?? true,
      enabledFlagIds: {
        for (final id in row?.enabledFlags ?? const <String>[])
          if (_knownFlagIds.contains(id)) id,
      },
      volumeStep: _clampStep(row?.volumeStep ?? 5),
      streamMode:
          CastStreamMode.values.asNameMap()[row?.streamMode] ??
          CastStreamMode.proxy,
      supportsSetNext: row?.supportsSetNext,
      availableFlags: compatibilityFlagsFor(stored ?? kind),
      audioProcessing:
          (row?.enabledFlags.contains(_audioProcessingOffId) ?? false)
          ? CastAudioProcessing.off
          : CastAudioProcessing.auto,
      noRendered: row?.enabledFlags.contains(_noRenderedId) ?? false,
      noCrossfade: _live(
        row?.enabledFlags ?? const [],
        _noCrossfadePrefix,
        _noCrossfadeDays,
        _today,
      ).isNotEmpty,
      crossfadeStall: _live(
        row?.enabledFlags ?? const [],
        _xfStallPrefix,
        _xfStallDays,
        _today,
      ).isNotEmpty,
    );
  }

  @override
  Future<void> markNoRendered(String deviceId) => _db.transaction(() async {
    final stored = (await _row(deviceId))?.enabledFlags ?? const [];
    if (stored.contains(_noRenderedId)) return;
    await _db
        .into(_table)
        .insertOnConflictUpdate(
          CastDevicesTableCompanion.insert(
            id: deviceId,
            enabledFlags: Value([...stored, _noRenderedId]),
          ),
        );
  });

  @override
  Future<void> markNoCrossfade(String deviceId) =>
      _mark(deviceId, _noCrossfadePrefix);

  @override
  Future<void> markCrossfadeStall(String deviceId) =>
      _mark(deviceId, _xfStallPrefix);

  Future<void> _mark(String deviceId, String prefix) =>
      _db.transaction(() async {
        final stored = (await _row(deviceId))?.enabledFlags ?? const [];
        await _db
            .into(_table)
            .insertOnConflictUpdate(
              CastDevicesTableCompanion.insert(
                id: deviceId,
                enabledFlags: Value([
                  ...stored.where((id) => !id.startsWith(prefix)),
                  '$prefix$_today',
                ]),
              ),
            );
      });

  @override
  Future<void> write(CastDeviceSettings settings) => _db.transaction(() async {
    final stored = (await _row(settings.deviceId))?.enabledFlags ?? const [];
    await _db
        .into(_table)
        .insertOnConflictUpdate(
          CastDevicesTableCompanion.insert(
            id: settings.deviceId,
            gapless: Value(settings.gapless),
            enabledFlags: Value([
              ...stored.where(
                (id) =>
                    !_knownFlagIds.contains(id) &&
                    id != _audioProcessingOffId &&
                    id != _noRenderedId &&
                    !_dated(id),
              ),
              if (settings.audioProcessing == CastAudioProcessing.auto &&
                  stored.contains(_noRenderedId))
                _noRenderedId,
              if (settings.audioProcessing == CastAudioProcessing.auto) ...[
                ..._live(stored, _noCrossfadePrefix, _noCrossfadeDays, _today),
                ..._live(stored, _xfStallPrefix, _xfStallDays, _today),
              ],
              if (settings.audioProcessing == CastAudioProcessing.off)
                _audioProcessingOffId,
              ...settings.enabledFlagIds,
            ]),
            volumeStep: Value(_clampStep(settings.volumeStep)),
            streamMode: Value(settings.streamMode.name),
            supportsSetNext: Value(settings.supportsSetNext),
          ),
        );
  });

  @override
  Stream<List<CastDevice>> watchKnownDevices() =>
      (_db.select(_table)
            ..where((t) => t.name.isNotNull())
            ..orderBy([
              (t) => OrderingTerm.desc(t.lastSeen),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .watch()
          .map(
            (rows) => [
              for (final r in rows)
                CastDevice(
                  id: r.id,
                  name: r.name!,
                  kind:
                      CastDeviceKind.values.asNameMap()[r.kind] ??
                      CastDeviceKind.upnp,
                  manual: r.manual,
                  lastSeen: DateTime.fromMillisecondsSinceEpoch(r.lastSeen),
                ),
            ],
          )
          .distinct(listEquals);

  @override
  Future<void> forget(String id) =>
      (_db.delete(_table)..where((t) => t.id.equals(id))).go();

  @override
  Future<void> remember(CastDevice device, {String? location}) =>
      _db.transaction(() async {
        final row = await _row(device.id);
        final name = resolveCastDeviceName(
          device,
          location: location,
          stored: row?.name,
        );
        await _db
            .into(_table)
            .insertOnConflictUpdate(
              CastDevicesTableCompanion.insert(
                id: device.id,
                kind: Value(device.kind.name),
                name: Value(name),
                location: Value.absentIfNull(location),
                manual: Value(device.manual || (row?.manual ?? false)),
                lastSeen: Value(
                  max(
                    row?.lastSeen ?? 0,
                    device.lastSeen.millisecondsSinceEpoch,
                  ),
                ),
              ),
            );
      });
}

/// The name `remember` stores: the incoming one, else the [stored] one, else
/// the host of [location], else the id. Shared with the in-memory fake.
String resolveCastDeviceName(
  CastDevice device, {
  String? location,
  String? stored,
}) {
  for (final name in [
    device.name.trim(),
    stored?.trim() ?? '',
    Uri.tryParse(location ?? '')?.host ?? '',
  ]) {
    if (name.isNotEmpty) return name;
  }
  return device.id;
}
