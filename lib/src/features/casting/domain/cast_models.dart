import 'package:flutter/foundation.dart' show immutable;

enum CastDeviceKind { upnp, cast }

/// A receiver. [id] is the UPnP UDN or Cast device id, stable across sessions.
@immutable
class CastDevice {
  const new({
    required this.id,
    required this.name,
    required this.kind,
    required this.lastSeen,
    this.manual = false,
  });

  final String id;
  final String name;
  final CastDeviceKind kind;

  /// Added by address rather than discovered.
  final bool manual;
  final DateTime lastSeen;

  @override
  bool operator ==(Object other) =>
      other is CastDevice &&
      other.id == id &&
      other.name == name &&
      other.kind == kind &&
      other.manual == manual &&
      other.lastSeen == lastSeen;

  @override
  int get hashCode => Object.hash(id, name, kind, manual, lastSeen);
}

enum CastStatus { idle, connecting, casting, reconnecting, handingBack }

/// What the active receiver can do; the UI hides what is false.
class CastCapabilities {
  const new({
    this.seek = false,
    this.gapless = false,
    this.volume = false,
    this.crossfade = false,
    this.replayGain = false,
    this.eq = false,
    this.speed = false,
  });

  /// Local playback supports everything.
  const new local()
    : seek = true,
      gapless = true,
      volume = true,
      crossfade = true,
      replayGain = true,
      eq = true,
      speed = true;

  const new none()
    : seek = false,
      gapless = false,
      volume = false,
      crossfade = false,
      replayGain = false,
      eq = false,
      speed = false;

  final bool seek;
  final bool gapless;
  final bool volume;
  final bool crossfade;
  final bool replayGain;
  final bool eq;
  final bool speed;
}

enum CastStreamMode { proxy, directApiKey, directToken }

class CastSessionState {
  const new({
    required this.status,
    required this.device,
    required this.capabilities,
    required this.volume,
    required this.volumeStep,
    required this.streamMode,
    required this.queueOnReceiver,
  });

  const new idle()
    : status = CastStatus.idle,
      device = null,
      capabilities = const CastCapabilities.local(),
      volume = 1,
      volumeStep = 5,
      streamMode = null,
      queueOnReceiver = false;

  final CastStatus status;
  final CastDevice? device;

  /// Capabilities of the active output: local when idle, the receiver's when
  /// casting.
  final CastCapabilities capabilities;

  /// Receiver volume, 0..1.
  final double volume;

  /// Volume key step in percent points.
  final int volumeStep;
  final CastStreamMode? streamMode;
  final bool queueOnReceiver;
}

enum CastDiscoveryBlock {
  none,
  noWifi,
  localNetworkDenied,
  multicastUnavailable,
}

class CastDiscoveryState {
  const new({
    this.devices = const [],
    this.scanning = false,
    this.block = CastDiscoveryBlock.none,
  });

  final List<CastDevice> devices;
  final bool scanning;
  final CastDiscoveryBlock block;
}

enum ManualDeviceResult {
  ok,
  invalidAddress,
  unreachable,
  notARenderer,

  /// A public address: receivers are only added on the local network.
  notLocal,
}

/// The only user-visible cast events; every other failure stays silent.
sealed class CastNotice {
  const new();
}

class HandedBackAfterFailure extends CastNotice {
  const new(this.deviceName);

  final String deviceName;
}

class ApiKeyNeeded extends CastNotice {
  const new(this.serverId);

  final String serverId;
}

/// Emitted at most once ever, by the controller.
class FirstDirectTokenCast extends CastNotice {
  const new();
}

class CastCompatibilityFlag {
  const new({required this.id, required this.labelKey});

  final String id;
  final String labelKey;
}

class CastDeviceSettings {
  const new({
    required this.deviceId,
    this.gapless = true,
    this.enabledFlagIds = const {},
    this.volumeStep = 5,
    this.streamMode = CastStreamMode.proxy,
    this.supportsSetNext,
    this.availableFlags = const [],
  });

  final String deviceId;
  final bool gapless;
  final Set<String> enabledFlagIds;
  final int volumeStep;
  final CastStreamMode streamMode;

  /// Null until the receiver has been probed.
  final bool? supportsSetNext;
  final List<CastCompatibilityFlag> availableFlags;
}

enum CastApiKeyState { unsupported, navisManaged, pasteRequired, rejected }
