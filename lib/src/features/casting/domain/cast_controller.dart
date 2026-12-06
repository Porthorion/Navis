import 'package:navis/src/features/casting/domain/cast_models.dart';

abstract interface class CastController {
  CastSessionState get session;
  Stream<CastSessionState> get sessionChanges;
  CastDiscoveryState get discovery;
  Stream<CastDiscoveryState> get discoveryChanges;
  Stream<CastNotice> get notices;
  Future<void> startDiscovery();
  Future<void> stopDiscovery();
  Future<ManualDeviceResult> addManualDevice(String address);
  Future<void> connect(String deviceId);

  /// Hands playback back to local at the same position.
  Future<void> disconnect();
  Future<void> setVolume(double volume);

  /// [direction] is +1 or -1; moves by [CastSessionState.volumeStep].
  Future<void> stepVolume(int direction);
  void dispose();
}

abstract interface class CastDeviceSettingsStore {
  Future<CastDeviceSettings> read(String deviceId);
  Future<void> write(CastDeviceSettings settings);
}

abstract interface class CastApiKeyController {
  CastApiKeyState stateFor(String serverId);

  /// Whether Navis can create the key itself (Navidrome with
  /// `apiKeyAuthentication`); false means paste only. Sync, no I/O.
  bool canCreateNavisKey(String serverId);
  Stream<CastApiKeyState> changesFor(String serverId);
  Future<void> createNavisCastKey(String serverId);
  Future<void> pasteKey(String serverId, String key);
  Future<void> revokeKey(String serverId);
}
