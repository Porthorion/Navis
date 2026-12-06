import 'dart:async';

import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:rxdart/rxdart.dart';

/// In-memory stand-in for the real cast stack; tests script it through the
/// public fields and methods. Streams are synchronous broadcasts so providers
/// reflect changes immediately.
class FakeCastController
    implements CastController, CastDeviceSettingsStore, CastApiKeyController {
  new();

  final _sessionStream = StreamController<CastSessionState>.broadcast(
    sync: true,
  );
  final _discoveryStream = StreamController<CastDiscoveryState>.broadcast(
    sync: true,
  );
  final _noticeStream = StreamController<CastNotice>.broadcast(sync: true);
  final _keyStreams = <String, StreamController<CastApiKeyState>>{};
  final _keyStates = <String, CastApiKeyState>{};
  final _settings = <String, CastDeviceSettings>{};
  final _known = BehaviorSubject<List<CastDevice>>.seeded(const []);

  CastSessionState _session = const CastSessionState.idle();
  CastDiscoveryState _discovery = const CastDiscoveryState();
  bool _directTokenNoticeShown = false;

  /// Capabilities the next [connect] reports.
  CastCapabilities connectCapabilities = const CastCapabilities(
    seek: true,
    volume: true,
  );
  CastStreamMode connectStreamMode = CastStreamMode.proxy;

  /// Makes [connect] fail: back to idle with [HandedBackAfterFailure].
  bool failConnect = false;

  /// What [addManualDevice] returns; only [ManualDeviceResult.ok] adds one.
  ManualDeviceResult manualResult = ManualDeviceResult.ok;
  bool disposed = false;

  @override
  CastSessionState get session => _session;
  @override
  Stream<CastSessionState> get sessionChanges => _sessionStream.stream;
  @override
  CastDiscoveryState get discovery => _discovery;
  @override
  Stream<CastDiscoveryState> get discoveryChanges => _discoveryStream.stream;
  @override
  Stream<CastNotice> get notices => _noticeStream.stream;

  // Scripting helpers.

  void addDevice(CastDevice device) => _setDiscovery(
    devices: [..._discovery.devices.where((d) => d.id != device.id), device],
  );

  void removeDevice(String id) => _setDiscovery(
    devices: _discovery.devices.where((d) => d.id != id).toList(),
  );

  void setBlock(CastDiscoveryBlock block) => _setDiscovery(block: block);

  void forceSession(CastSessionState state) => _setSession(state);

  void emitNotice(CastNotice notice) {
    if (!disposed) _noticeStream.add(notice);
  }

  void _setSession(CastSessionState state) {
    if (disposed) return;
    _session = state;
    _sessionStream.add(state);
  }

  void _setDiscovery({
    List<CastDevice>? devices,
    bool? scanning,
    CastDiscoveryBlock? block,
  }) {
    if (disposed) return;
    _discovery = CastDiscoveryState(
      devices: devices ?? _discovery.devices,
      scanning: scanning ?? _discovery.scanning,
      block: block ?? _discovery.block,
    );
    _discoveryStream.add(_discovery);
  }

  CastSessionState _with({
    CastStatus? status,
    CastDevice? device,
    bool clearDevice = false,
    CastCapabilities? capabilities,
    double? volume,
    CastStreamMode? streamMode,
  }) => CastSessionState(
    status: status ?? _session.status,
    device: clearDevice ? null : device ?? _session.device,
    capabilities: capabilities ?? _session.capabilities,
    volume: volume ?? _session.volume,
    volumeStep: _session.volumeStep,
    streamMode: clearDevice ? null : streamMode ?? _session.streamMode,
    queueOnReceiver: _session.queueOnReceiver,
  );

  @override
  Future<void> startDiscovery() async => _setDiscovery(scanning: true);

  @override
  Future<void> stopDiscovery() async => _setDiscovery(scanning: false);

  @override
  Future<ManualDeviceResult> addManualDevice(String address) async {
    if (manualResult == ManualDeviceResult.ok) {
      addDevice(
        CastDevice(
          id: 'manual:$address',
          name: address,
          kind: CastDeviceKind.upnp,
          manual: true,
          lastSeen: DateTime.now(),
        ),
      );
    }
    return manualResult;
  }

  @override
  Future<void> connect(String deviceId) async {
    final device = _discovery.devices
        .where((d) => d.id == deviceId)
        .firstOrNull;
    if (device == null) throw StateError('Unknown cast device $deviceId');
    _setSession(
      _with(
        status: CastStatus.connecting,
        device: device,
        streamMode: connectStreamMode,
      ),
    );
    await Future<void>.value();
    // A disconnect or another connect during the await wins.
    if (_session.status != CastStatus.connecting ||
        _session.device?.id != deviceId) {
      return;
    }
    if (failConnect) {
      _setSession(_with(status: CastStatus.handingBack));
      _setSession(const CastSessionState.idle());
      emitNotice(HandedBackAfterFailure(device.name));
      return;
    }
    _setSession(
      _with(status: CastStatus.casting, capabilities: connectCapabilities),
    );
    if (connectStreamMode == CastStreamMode.directToken &&
        !_directTokenNoticeShown) {
      _directTokenNoticeShown = true;
      emitNotice(const FirstDirectTokenCast());
    }
  }

  @override
  Future<void> disconnect() async {
    if (_session.status == CastStatus.idle) return;
    _setSession(_with(status: CastStatus.handingBack));
    await Future<void>.value();
    _setSession(const CastSessionState.idle());
  }

  @override
  Future<void> setVolume(double volume) async =>
      _setSession(_with(volume: volume.clamp(0.0, 1.0)));

  @override
  Future<void> stepVolume(int direction) =>
      setVolume(_session.volume + direction.sign * _session.volumeStep / 100);

  @override
  Future<CastDeviceSettings> read(String deviceId) async {
    final s = _settings[deviceId] ?? CastDeviceSettings(deviceId: deviceId);
    return CastDeviceSettings(
      deviceId: deviceId,
      gapless: s.gapless,
      enabledFlagIds: {
        for (final id in s.enabledFlagIds)
          if (kUpnpCompatibilityFlags.any((f) => f.id == id)) id,
      },
      volumeStep: s.volumeStep.clamp(1, 25),
      streamMode: s.streamMode,
      supportsSetNext: s.supportsSetNext,
      availableFlags: kUpnpCompatibilityFlags,
    );
  }

  @override
  Future<void> write(CastDeviceSettings settings) async =>
      _settings[settings.deviceId] = settings;

  @override
  Stream<List<CastDevice>> watchKnownDevices() =>
      _known.stream.distinct(listEquals);

  @override
  Future<void> forget(String id) async {
    _settings.remove(id);
    _setKnown(_known.value.where((d) => d.id != id).toList());
  }

  @override
  Future<void> remember(CastDevice device, {String? location}) async {
    final old = _known.value.where((d) => d.id == device.id).firstOrNull;
    final named = CastDevice(
      id: device.id,
      name: resolveCastDeviceName(
        device,
        location: location,
        stored: old?.name,
      ),
      kind: device.kind,
      manual: device.manual || (old?.manual ?? false),
      lastSeen: old != null && old.lastSeen.isAfter(device.lastSeen)
          ? old.lastSeen
          : device.lastSeen,
    );
    _setKnown(
      [..._known.value.where((d) => d.id != device.id), named]..sort((a, b) {
        final byTime = b.lastSeen.compareTo(a.lastSeen);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      }),
    );
  }

  void _setKnown(List<CastDevice> devices) {
    if (!disposed) _known.add(devices);
  }

  @override
  CastApiKeyState stateFor(String serverId) =>
      _keyStates[serverId] ?? CastApiKeyState.unsupported;

  @override
  bool canCreateNavisKey(String serverId) => true;

  @override
  Stream<CastApiKeyState> changesFor(String serverId) =>
      (_keyStreams[serverId] ??= StreamController<CastApiKeyState>.broadcast(
        sync: true,
      )).stream;

  void _setKey(String serverId, CastApiKeyState state) {
    if (disposed) return;
    _keyStates[serverId] = state;
    _keyStreams[serverId]?.add(state);
  }

  @override
  Future<void> createNavisCastKey(String serverId) async =>
      _setKey(serverId, CastApiKeyState.navisManaged);

  @override
  Future<void> pasteKey(String serverId, String key) async =>
      _setKey(serverId, CastApiKeyState.navisManaged);

  @override
  Future<void> revokeKey(String serverId) async =>
      _setKey(serverId, CastApiKeyState.pasteRequired);

  @override
  void dispose() {
    if (disposed) return;
    disposed = true;
    unawaited(_sessionStream.close());
    unawaited(_discoveryStream.close());
    unawaited(_noticeStream.close());
    unawaited(_known.close());
    for (final s in _keyStreams.values) {
      unawaited(s.close());
    }
  }
}
