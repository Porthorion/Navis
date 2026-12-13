import 'package:flutter/foundation.dart';

/// Version of the weak-device rules in [classifyDevice]. Logged and stored
/// beside the verdict, so a rule change re-evaluates every install once.
const int kPerformanceCheckVersion = 1;

const int _gib = 1024 * 1024 * 1024;

/// A nominal 3 GB Android phone reports about 2.8 GiB, a 4 GB one about
/// 3.6 GiB; iPhone 8, X, XR and SE 2 (2-3 GB) fall below this too.
const int _weakMemoryBytes = 3 * _gib + _gib ~/ 4;

enum DeviceTier { capable, weak }

enum PerformanceModePreference { auto, on, off }

enum PerformanceModeReason { userOn, weakDevice, thermal, batterySaver }

/// Thermal status in ascending severity (Android `THERMAL_STATUS_*`, iOS
/// `ProcessInfo.ThermalState` mapped nominal/fair/serious/critical).
enum ThermalLevel {
  none,
  light,
  moderate,
  severe,
  critical;

  static ThermalLevel parse(Object? name) => values.firstWhere(
    (level) => level.name == name,
    orElse: () => ThermalLevel.none,
  );
}

/// Cheap platform signals read once per launch. Every field is optional: a
/// missing key judges nothing.
@immutable
class DeviceProfile {
  const new({
    this.isIos = false,
    this.isLowRamDevice,
    this.memoryBytes,
    this.memoryClassMb,
    this.cores,
    this.sdkInt,
    this.mediaPerformanceClass,
    this.maxRefreshHz,
    this.model,
  });

  /// Reads the map of `getPerformanceProfile`. iOS is told apart by its
  /// `physicalMemoryBytes` key (Android sends `totalMemBytes`).
  factory fromMap(Map<Object?, Object?> map) {
    int? intOf(String key) => switch (map[key]) {
      final num value => value.toInt(),
      _ => null,
    };
    bool? boolOf(String key) => switch (map[key]) {
      final bool value => value,
      _ => null,
    };
    String? stringOf(String key) => switch (map[key]) {
      final String value => value,
      _ => null,
    };
    final isIos = map.containsKey('physicalMemoryBytes');
    return DeviceProfile(
      isIos: isIos,
      isLowRamDevice: boolOf('isLowRamDevice'),
      memoryBytes: intOf(isIos ? 'physicalMemoryBytes' : 'totalMemBytes'),
      memoryClassMb: intOf('memoryClassMb'),
      cores: intOf('cores'),
      sdkInt: intOf('sdkInt'),
      mediaPerformanceClass: intOf('mediaPerformanceClass'),
      maxRefreshHz: switch (map['maxRefreshHz']) {
        final num value => value.toDouble(),
        _ => null,
      },
      model: stringOf('socModel') ?? stringOf('machine'),
    );
  }

  final bool isIos;
  final bool? isLowRamDevice;
  final int? memoryBytes;
  final int? memoryClassMb;
  final int? cores;
  final int? sdkInt;
  final int? mediaPerformanceClass;
  final double? maxRefreshHz;
  final String? model;

  Map<String, Object?> toJson() => <String, Object?>{
    'platform': isIos ? 'ios' : 'android',
    'isLowRamDevice': isLowRamDevice,
    'memoryBytes': memoryBytes,
    'memoryClassMb': memoryClassMb,
    'cores': cores,
    'sdkInt': sdkInt,
    'mediaPerformanceClass': mediaPerformanceClass,
    'maxRefreshHz': maxRefreshHz,
    'model': model,
  };
}

/// Pure weak-device rule; a missing profile (desktop, tests) is capable.
DeviceTier classifyDevice(DeviceProfile? profile) {
  if (profile == null) return DeviceTier.capable;
  final memory = profile.memoryBytes;
  final lowMemory = memory != null && memory < _weakMemoryBytes;
  if (profile.isIos) {
    // ProMotion phones are never weak.
    final promotion = (profile.maxRefreshHz ?? 0) > 60;
    return lowMemory && !promotion ? DeviceTier.weak : DeviceTier.capable;
  }
  if ((profile.mediaPerformanceClass ?? 0) >= 31) return DeviceTier.capable;
  final cores = profile.cores ?? 0;
  final sdk = profile.sdkInt ?? 0;
  final weak =
      (profile.isLowRamDevice ?? false) ||
      lowMemory ||
      (cores > 0 && cores <= 4) ||
      (sdk > 0 && sdk <= 27);
  return weak ? DeviceTier.weak : DeviceTier.capable;
}

/// Stored in `cache_system_state` row 5: `version * 10 + tier`.
int encodeTierVerdict(
  DeviceTier tier, {
  int version = kPerformanceCheckVersion,
}) => version * 10 + tier.index;

/// The cached tier whatever its check version (it is a good guess until the
/// post-first-frame check re-evaluates); absent or unreadable is capable.
DeviceTier decodeTierVerdict(int? stored) =>
    stored != null && stored % 10 == DeviceTier.weak.index
    ? DeviceTier.weak
    : DeviceTier.capable;

/// Thermal state with hysteresis: hot at [hotAt] or above, cleared only after
/// the status stayed at `light` or below for [clearAfter] without a break.
class ThermalHysteresis {
  new({required this.hotAt, this.clearAfter = const Duration(seconds: 120)});

  final ThermalLevel hotAt;
  final Duration clearAfter;
  bool _hot = false;
  DateTime? _coolSince;

  bool get hot => _hot;

  /// Feeds one reading taken at [now] and returns whether the device is hot.
  bool update(ThermalLevel level, DateTime now) {
    if (level.index >= hotAt.index) {
      _hot = true;
      _coolSince = null;
    } else if (_hot) {
      if (level.index > ThermalLevel.light.index) {
        _coolSince = null;
      } else {
        final since = _coolSince ??= now;
        if (now.difference(since) >= clearAfter) {
          _hot = false;
          _coolSince = null;
        }
      }
    }
    return _hot;
  }
}

/// What the app reads. Performance Mode is an overlay: it never writes to
/// the user's settings, and Auto never stores anything.
@immutable
class PerformanceModeState {
  const new({
    this.preference = PerformanceModePreference.auto,
    this.tier = DeviceTier.capable,
    this.thermal = ThermalLevel.none,
    this.thermalHot = false,
    this.powerSave = false,
  });

  final PerformanceModePreference preference;
  final DeviceTier tier;
  final ThermalLevel thermal;
  final bool thermalHot;
  final bool powerSave;

  /// Off always wins, then On, then Auto's signals.
  PerformanceModeReason? get reason => switch (preference) {
    PerformanceModePreference.off => null,
    PerformanceModePreference.on => PerformanceModeReason.userOn,
    PerformanceModePreference.auto =>
      tier == DeviceTier.weak
          ? PerformanceModeReason.weakDevice
          : thermalHot
          ? PerformanceModeReason.thermal
          : powerSave
          ? PerformanceModeReason.batterySaver
          : null,
  };

  bool get active => reason != null;

  @override
  bool operator ==(Object other) =>
      other is PerformanceModeState &&
      other.preference == preference &&
      other.tier == tier &&
      other.thermal == thermal &&
      other.thermalHot == thermalHot &&
      other.powerSave == powerSave;

  @override
  int get hashCode =>
      Object.hash(preference, tier, thermal, thermalHot, powerSave);
}
