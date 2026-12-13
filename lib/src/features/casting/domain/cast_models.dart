import 'package:flutter/foundation.dart' show immutable, listEquals;

enum CastDeviceKind { upnp, cast, sonos }

/// Sonos household grouping seen from one room. A standalone room is a group
/// of one; [coordinatorId] changes on handover with no user action.
@immutable
class CastGroupInfo {
  const new({
    required this.id,
    required this.coordinatorId,
    required this.memberIds,
  });

  final String id;
  final String coordinatorId;
  final List<String> memberIds;

  @override
  bool operator ==(Object other) =>
      other is CastGroupInfo &&
      other.id == id &&
      other.coordinatorId == coordinatorId &&
      listEquals(other.memberIds, memberIds);

  @override
  int get hashCode => Object.hash(id, coordinatorId, Object.hashAll(memberIds));
}

/// Why a discovered receiver cannot be cast to until the user acts.
enum CastDeviceIssue {
  /// Sonos answered the description fetch with 403: UPnP is switched off in
  /// the Sonos app (Privacy).
  upnpDisabled,
}

/// A receiver. [id] is the UPnP UDN or Cast device id, stable across sessions.
@immutable
class CastDevice {
  const new({
    required this.id,
    required this.name,
    required this.kind,
    required this.lastSeen,
    this.manual = false,
    this.group,
    this.issue,
    this.alt,
    this.mergeKey,
  });

  final String id;
  final String name;
  final CastDeviceKind kind;

  /// Added by address rather than discovered.
  final bool manual;
  final DateTime lastSeen;

  /// Sonos only: the room's group.
  final CastGroupInfo? group;
  final CastDeviceIssue? issue;

  /// The same renderer seen through the other protocol (BE-26); null if none.
  /// A snapshot, never nested: `alt.alt` is always null.
  final CastDevice? alt;

  /// The IPv4 host this entry may merge on (BE-26): a Cast receiver and a
  /// plain UPnP renderer that are alone on one host. Null for everything
  /// else, which can never merge.
  final String? mergeKey;

  /// Whether [deviceId] names this entry or its [alt].
  bool matches(String deviceId) => deviceId == id || deviceId == alt?.id;

  /// A stable picker key: the host for a row that can merge (it survives one
  /// side expiring and returning, which changes [id]), else [id].
  String get rowKey => mergeKey ?? id;

  /// This entry with [other] as its [alt] (and [name] as its display name, if
  /// given: a merged row shows one name whichever entry is live).
  CastDevice withAlt(CastDevice? other, {String? name}) {
    assert(other == null || other.alt == null, 'alt is never nested');
    return CastDevice(
      id: id,
      name: name ?? this.name,
      kind: kind,
      lastSeen: lastSeen,
      manual: manual,
      group: group,
      issue: issue,
      alt: other,
      mergeKey: mergeKey,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CastDevice &&
      other.alt == alt &&
      other.mergeKey == mergeKey &&
      other.group == group &&
      other.issue == issue &&
      other.id == id &&
      other.name == name &&
      other.kind == kind &&
      other.manual == manual &&
      other.lastSeen == lastSeen;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    kind,
    manual,
    lastSeen,
    group,
    issue,
    alt,
    mergeKey,
  );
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
    this.groups = false,
    this.memberVolume = false,
    this.rendered = false,
    this.applyNow = false,
    this.renderable = false,
  });

  /// Local playback supports everything.
  const new local()
    : seek = true,
      gapless = true,
      volume = true,
      crossfade = true,
      replayGain = true,
      eq = true,
      speed = true,
      groups = false,
      memberVolume = false,
      rendered = false,
      applyNow = false,
      renderable = false;

  const new none()
    : seek = false,
      gapless = false,
      volume = false,
      crossfade = false,
      replayGain = false,
      eq = false,
      speed = false,
      groups = false,
      memberVolume = false,
      rendered = false,
      applyNow = false,
      renderable = false;

  final bool seek;
  final bool gapless;
  final bool volume;
  final bool crossfade;
  final bool replayGain;
  final bool eq;
  final bool speed;

  /// The receiver is a group of rooms: [CastSessionState.volume] is the group
  /// volume and rooms can join and leave.
  final bool groups;

  /// Each group member has its own volume ([CastSessionState.members]).
  final bool memberVolume;

  /// The current track is Navis-rendered (EQ, speed, ReplayGain applied by
  /// Navis, so changes take effect from the next track). Always false until
  /// rendering exists.
  final bool rendered;

  /// "Apply now" is offered: [CastController.applyProcessingNow] restarts the
  /// current track with the new processing. While rendering and the current
  /// track is Navis-rendered or a passthrough that can be rendered.
  final bool applyNow;

  /// The session can render (a render cache is held and rendering has not
  /// stopped), so processing changes reach the receiver as Navis-rendered
  /// tracks; the UI shows the next-track hint when [rendered] or [renderable].
  final bool renderable;
}

/// One room of the casting group.
@immutable
class CastGroupMember {
  const new({
    required this.deviceId,
    required this.name,
    required this.volume,
    this.fixedVolume = false,
  });

  final String deviceId;
  final String name;

  /// 0..1.
  final double volume;

  /// The room has no adjustable volume (line-level output).
  final bool fixedVolume;

  @override
  bool operator ==(Object other) =>
      other is CastGroupMember &&
      other.deviceId == deviceId &&
      other.name == name &&
      other.volume == volume &&
      other.fixedVolume == fixedVolume;

  @override
  int get hashCode => Object.hash(deviceId, name, volume, fixedVolume);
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
    this.members = const [],
  });

  const new idle()
    : status = CastStatus.idle,
      device = null,
      capabilities = const CastCapabilities.local(),
      volume = 1,
      volumeStep = 5,
      streamMode = null,
      queueOnReceiver = false,
      members = const [];

  final CastStatus status;
  final CastDevice? device;

  /// Capabilities of the active output: local when idle, the receiver's when
  /// casting.
  final CastCapabilities capabilities;

  /// Receiver volume, 0..1; the group volume while casting to a Sonos group.
  final double volume;

  /// Volume key step in percent points.
  final int volumeStep;
  final CastStreamMode? streamMode;
  final bool queueOnReceiver;

  /// The rooms of the casting group; populated whenever the receiver reports
  /// a group, including while [CastCapabilities.groups] is still false.
  final List<CastGroupMember> members;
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

  /// A Sonos room with UPnP switched off in the Sonos app.
  upnpDisabled,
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

/// A Sonos room has UPnP switched off; the user must enable it in the Sonos app.
class SonosUpnpDisabled extends CastNotice {
  const new(this.deviceName);

  final String deviceName;
}

/// Direct mode with the account token is never offered to Sonos (it logs the
/// URLs it plays); the session uses the proxy instead. API-key direct is fine.
class SonosDirectTokenRefused extends CastNotice {
  const new(this.deviceName);

  final String deviceName;
}

/// The user chose direct mode, no API key could be used and account-token
/// direct is refused for this device [kind] (Cast never sends the account
/// token). The session uses the proxy instead; on iOS it also gets
/// [CastKeepAppOpen]. Sonos keeps its own [SonosDirectTokenRefused] for now.
class DirectTokenRefused extends CastNotice {
  const new(this.deviceName, this.kind);

  final String deviceName;
  final CastDeviceKind kind;
}

/// An iOS proxy session started: playback stops if Navis is suspended.
class CastKeepAppOpen extends CastNotice {
  const new(this.deviceName);

  final String deviceName;
}

/// Once per install, on the first API-key direct Cast: household devices can
/// read the stream link, the dedicated cast key is revoked when casting ends,
/// and "Revoke cast keys now" is in casting settings.
class FirstCastKeyDirect extends CastNotice {
  const new(this.deviceName);

  final String deviceName;
}

class CastCompatibilityFlag {
  const new({required this.id, required this.labelKey});

  final String id;
  final String labelKey;
}

/// "Navis audio processing" for a device: [auto] renders when possible,
/// [off] is always passthrough.
enum CastAudioProcessing { auto, off }

class CastDeviceSettings {
  const new({
    required this.deviceId,
    this.gapless = true,
    this.enabledFlagIds = const {},
    this.volumeStep = 5,
    this.streamMode = CastStreamMode.proxy,
    this.supportsSetNext,
    this.availableFlags = const [],
    this.audioProcessing = CastAudioProcessing.auto,
    this.noRendered = false,
    this.noCrossfade = false,
    this.crossfadeStall = false,
  });

  final String deviceId;
  final bool gapless;
  final Set<String> enabledFlagIds;
  final int volumeStep;
  final CastStreamMode streamMode;

  /// Null until the receiver has been probed.
  final bool? supportsSetNext;
  final List<CastCompatibilityFlag> availableFlags;
  final CastAudioProcessing audioProcessing;

  /// Read-only: set by `markNoRendered`, kept by `write`, cleared by writing
  /// [audioProcessing] `off`.
  final bool noRendered;

  /// Read-only: a live dated `no_crossfade:<day>` id (30 days); cleared by
  /// writing [audioProcessing] `off`.
  final bool noCrossfade;

  /// Read-only: a live dated `xf_stall:<day>` id (14 days).
  final bool crossfadeStall;
}

enum CastApiKeyState { unsupported, navisManaged, pasteRequired, rejected }
