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

  /// Hands playback back to local at the same position (paused). [signOut]
  /// stops the renderer and closes the media server first (the account is
  /// going away).
  Future<void> disconnect({bool signOut = false});
  Future<void> setVolume(double volume);

  /// [direction] is +1 or -1; moves by [CastSessionState.volumeStep].
  Future<void> stepVolume(int direction);

  /// Sonos: adds the room [deviceId] to the casting group. No-op elsewhere
  /// ([CastCapabilities.groups] false). Throws a `RendererException` when the
  /// speaker refuses or the room cannot join (the other Sonos generation, not
  /// verified). A room that coordinates another group takes only itself: that
  /// group is broken up.
  Future<void> joinGroup(String deviceId);

  /// Sonos: takes the room [deviceId] out of its group; throws when the
  /// speaker refuses. Leaving the coordinator hands the group to another room
  /// and the session follows the music (the session device becomes the new
  /// coordinator).
  Future<void> leaveGroup(String deviceId);

  /// Sonos: sets one room's volume, 0..1 (clamped).
  Future<void> setMemberVolume(String deviceId, double volume);

  /// Re-renders and restarts the current track at its position with the new
  /// processing. No-op unless [CastCapabilities.applyNow]; failures are silent.
  Future<void> applyProcessingNow();
  void dispose();
}

abstract interface class CastDeviceSettingsStore {
  /// [kind] only matters when the stored row has none (or there is no row):
  /// it then decides [CastDeviceSettings.availableFlags].
  Future<CastDeviceSettings> read(String deviceId, {CastDeviceKind? kind});
  Future<void> write(CastDeviceSettings settings);

  /// The renderer rejected rendered files: stop rendering for [deviceId]
  /// until its processing is set to off (which clears it). Idempotent.
  Future<void> markNoRendered(String deviceId);

  /// Crossfade tripped its auto-off on [deviceId]: stored dated, ignored
  /// after 30 days; setting processing to off clears it.
  Future<void> markNoCrossfade(String deviceId);

  /// A first crossfade stall trip (dated, 14 days); a second one within that
  /// window is a [markNoCrossfade].
  Future<void> markCrossfadeStall(String deviceId);

  /// Devices that were connected or added by hand, newest [CastDevice.lastSeen]
  /// first. A device whose settings were written but that was never remembered
  /// is not listed.
  Stream<List<CastDevice>> watchKnownDevices();

  /// Drops [id] from the known devices together with its settings.
  Future<void> forget(String id);

  /// Lists [device] as known and refreshes its name, [location] (kept when
  /// null) and lastSeen; its settings are untouched. A blank incoming name
  /// keeps the stored one, else becomes the host of [location], else the id.
  /// `manual` is sticky (a hand-added device stays manual when rediscovered)
  /// and lastSeen never moves backwards.
  Future<void> remember(CastDevice device, {String? location});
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

  /// The settings "Revoke cast keys now" action: hands a live Cast session
  /// back, then deletes every Navis Cast session key on [serverId]'s account
  /// and returns how many were deleted.
  Future<int> revokeCastKeys(String serverId);

  /// Deletes every recorded Cast session key of [serverId]'s account (sign-out
  /// runs it while the password still exists); false when nothing could be
  /// swept, so the caller may try again.
  Future<bool> sweepSessionKeys(String serverId);
}
